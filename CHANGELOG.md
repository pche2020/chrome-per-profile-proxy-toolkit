# Changelog

Dates are in Asia/Shanghai (UTC+8). This log covers verified changes only. It does not record personal accounts, email addresses, exit IPs, or private config paths.

## 3.0.0-rc.1 — Release candidate

- Added [V3](v3/README.md) alongside the legacy macOS workflow. The offline CLI checks anonymous profile data, builds a new directory per profile and rebuilds one profile from a matching snapshot. It leaves existing destinations and Clash configuration untouched.
- Added a Manifest V3 extension for local HTTP listeners. It separates the current selection from the next startup choice, checks control of Chrome proxy and WebRTC settings and warns about conflicts. The selected proxy policy omits a direct fallback for external destinations.
- Added an offline AI route review with a 1× floor, a pinned exit check and manual review above 1×. It makes no network changes.
- Added synthetic examples, Python CLI tests, mocked Chrome API tests and ignore rules for local artifacts.

## 1.0.0 — 2026-11-27

- First public GitHub release, with a downloadable macOS zip on the [Releases](https://github.com/pche2020/chrome-per-profile-proxy-toolkit/releases) page.

## 2026-11-27

- Fixed a refresh-nodes failure: the wrapper redirected stderr to `internal/node-snapshots/last-refresh.err` (the Chinese tree uses `内部/节点快照/`). If that directory did not exist, bash could not open the redirect, and the whole refresh was reported as failed even when the parser was fine. The wrapper now runs `mkdir -p` on the snapshot directory before redirecting.
- Added a double-click `Verify-Setup` entry (Chinese tree: `验证配置`). Success now includes whether the matching unpacked extension is loaded and enabled in that Chrome profile. The check reads only Preferences / Secure Preferences.
- Added a `Refresh-Nodes` entry (Chinese tree: `刷新节点`). It re-reads every current subscription, shows only the incremental delta, and updates a configured account when the selected node was renamed. Matching uses a stable fingerprint (type + server + port, plus a secret-free object hash when needed). Wording changes on info items (traffic, expiry, and similar) are not treated as a rename. If the fingerprint is no longer in any subscription, the user is told to choose again. The toolkit does not switch to a different server and does not change the dedicated listen port.

## 2026-11-26

- Per-account “Disable-Restore-Defaults” (Chinese tree: `关闭-恢复默认`). Restore is now a numbered 1–4 path in the guide, and the root folder is organized around one-click install and one-click restore.
- Emergency whole-file rollback is separate from everyday disable/restore, and it requires typing `YES` before any file is changed.
- The old disable script was changed so it deletes only this account’s marker block. It no longer replaces `Script.js` as a whole.
- One-click install confirms the account by the Gmail address signed in to that Chrome profile, then shows “email → profile name → directory” before continuing.
- Subscription parsing is general: block, flow, mixed, nested, and quoted Clash YAML, plus local proxy-providers caches. An empty node list is an error; the user is not asked to guess a name or enter an IP.
- Dedicated-port validation covers 17842–17999, skips ports already in use (including Clash main ports), explains who is using a taken port, and recommends a free one. The same account may reuse its existing port on overwrite.
- After install or enable, the toolkit runs the shared success checks and shows either “Setup complete” or “One more step.”
