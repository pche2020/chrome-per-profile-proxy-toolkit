# Local Route Switch · 3.0.0-rc.1

Build one unpacked Chrome extension per profile from a list of local HTTP proxy ports. The build runs offline. It never opens Chrome, installs a proxy, edits Clash or changes the system proxy. The [legacy macOS installer](../README.md#legacy-v1-macos-workflow) is a separate workflow.

## Try the offline demo

Run these commands from the repository root with Python 3.10+ and its standard library. Each output directory must be new and its parent must exist.

```sh
python3 -B v3/toolkit.py check v3/examples/demo.json
python3 -B v3/toolkit.py build v3/examples/demo.json --out ../v3-build
python3 -B v3/toolkit.py restore ../v3-build/alpha/snapshot.json --profile alpha --out ../v3-restore
```

The [demo](examples/demo.json) contains fictional profiles. `alpha` starts on the sample port 18081 and has a second option on 18082. `bravo` starts with independent routing off and offers 18083. Each gets an `extension/` folder and a sibling `snapshot.json`. Restore creates only `alpha` in the new tree.

**Stop here for an offline trial.** Nothing has connected to a proxy. The sample ports are arbitrary. Loading an extension immediately applies its settings and could send traffic to an unrelated local service.

## Use your own listeners

1. Make a private copy of the demo outside the repository. Use aliases such as `alpha`. Keep account names, credentials, subscriptions, public IPs and personal records out of the file.
2. Assign each route a unique ID, a short label and a unique integer port within its profile. IDs start with a lowercase letter and contain up to 32 lowercase letters, digits, underscores or hyphens. Reserve `off` for disabling the override. Set `defaultRoute` to a route ID or `off`. Use only trusted HTTP proxy listeners on `127.0.0.1` that you have already verified. A SOCKS-only port needs a separate HTTP-compatible listener.
3. Repeat `check` and `build` with your private file and a new destination. Check validates the file structure. Verify that each port belongs to the expected local process separately.
4. In a test Chrome profile, open `chrome://extensions`, enable **Developer mode**, select **Load unpacked** and choose that profile’s generated `extension/` folder. The template in this repository contains sample data. Avoid running multiple proxy managers in one profile.
5. Confirm the alias and port in the popup. **Use now** changes the current selection. **Startup** chooses the next Chrome launch. A **!** badge means you should stop and check extension control, policy conflicts and the listener before browsing. Verify the actual public exit independently, including after a restart and any upstream change.

### Scope and rollback

The extension requires Chrome 120+ and regular windows. It requests `storage` for choices, `proxy` for the profile’s proxy policy and `privacy` to restrict non-proxied WebRTC UDP. Its selected policy sends loopback requests directly and has no direct fallback for external destinations. If control is unavailable, the extension cannot guarantee blocking. A successful policy check says nothing about listener health, public IP, other applications or device-wide traffic.

Choose **OFF** with both **Use now** and **Startup** to release this extension’s overrides now and on the next launch. Chrome may then use another proxy or a direct connection. Disable the extension to retire it. Keep the previous trusted folder until you verify the replacement. A snapshot stores one profile’s **build input** and a checksum for accidental changes. Restore uses the current templates. It cannot restore browser sessions, popup changes, extension storage or proxy service settings. Only restore trusted snapshots.

## Review AI routes offline

```sh
python3 -B v3/routes.py v3/examples/routes.json --gb 10
```

The [synthetic observations](examples/routes.json) model a dedicated AI exit and several upstream relays. In this example `N02` wins at 1× and 120 ms median latency. Ten GB of traffic would consume an estimated 10 GB of quota, excluding overhead.

Use one comparable, recent test window. Record the expected and observed exit aliases and mark each sample successful only after checking the full path. A changed, unknown or unhealthy exit blocks a recommendation. Candidates need successful samples through the pinned exit and a known multiplier **at least 1×**. Lower and unknown rates are excluded. Eligible candidates are ranked by multiplier, then median latency. A result above 1× requires manual review. The report neither measures the network nor configures automatic ranking or failover in Chrome, Clash or Karing.

## 中文快速指引

在仓库根目录运行上面的三条试用命令。示例只有两个虚构账号，生成和恢复都只写新目录，不修改 Clash 或浏览器。离线体验到此即可。实际使用前请把示例端口换成自己核实过的本地 HTTP 代理端口，再到对应的 Chrome 测试配置中加载生成的扩展。加载后立即生效。

“Use now”管本次选择，“Startup”管下次启动。两项都切到 OFF 可释放扩展的代理设置。真实出口需另行验证。线路报告只分析已有记录，从 1× 起选，高于 1× 需人工复核，不自动切换前置。私人配置、账号快照和生成目录请保留在仓库外。

## Offline tests

```sh
python3 -B -m unittest discover -s v3/tests
node --test v3/tests/extension.test.cjs
```

The Node.js tests use mocked Chrome APIs. Live browser and network verification are separate steps. Review the staged file list and diff before publishing. Ignore rules cannot protect tracked files or secrets pasted into source.
