# Chrome Per-Profile Proxy Toolkit · v2.0.1

<p align="center">
  <img src="assets/banner.png" alt="Chrome Per-Profile Proxy Toolkit v2.0.1 Architecture" width="100%" />
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-v2.0.1-2563eb?style=flat-square" alt="Version 2.0.1" />
  <img src="https://img.shields.io/badge/platform-macOS-0f172a?style=flat-square&logo=apple" alt="macOS" />
  <img src="https://img.shields.io/badge/client-Clash%20Verge%20Rev-0284c7?style=flat-square" alt="Clash Verge Rev" />
  <img src="https://img.shields.io/badge/extension-Manifest%20V3-16a34a?style=flat-square&logo=googlechrome&logoColor=white" alt="Chrome MV3" />
  <img src="https://img.shields.io/badge/license-MIT-64748b?style=flat-square" alt="MIT License" />
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English Documentation</a> · <a href="AGENTS.md">AI Agent 自动部署规范</a> · <a href="HOW-IT-WORKS.md">底层原理与边界</a>
</p>

---

**Chrome Per-Profile Proxy Toolkit** 是一套面向 macOS 的本地浏览器多窗口网络层代理隔离工具。它通过外科手术式标记块在 **Clash Verge (Rev)** 的全局扩展脚本 `Script.js` 中为指定的 **Google Chrome Profile** 建立独立本地回环监听端口（`127.0.0.1:17801–17999`），并生成配套的 **Manifest V3 隔离守卫扩展（v2.0.1）**。

整个过程**不修改 macOS 系统全局代理、不触碰 TUN 虚拟网卡、不篡改订阅规则文件（`Merge.yaml`），也不改变其他未绑定 Chrome 窗口的原有分流**。

---

## 核心特性与方案对比

| 评估维度 | 全局切换代理节点 | 常规 PAC 代理切换扩展 | 商业指纹浏览器 | 本工具包 (`v2.0.1`) |
| :--- | :--- | :--- | :--- | :--- |
| **单窗口独立代理端口** | ❌ 所有窗口同时切线 | ⚠️ 需手动维护端口与规则 | ✅ 支持 | ✅ **按 Chrome 物理 Profile 目录硬绑定独立端口** |
| **代理控制权失控告警** | ❌ 无概念 | ⚠️ 被其他扩展抢占常静默失效 | ✅ 独立内核 | ✅ **实时校验 `levelOfControl`，冲突即亮红标 `!`** |
| **Fail-Closed 断流阻断** | ❌ 客户端退出即本机直连 | ❌ 端口不可达常回退 `DIRECT` | ⚠️ 视配置而定 | ✅ **持有控制权时：端口不可达即阻断常规网页直连回退** |
| **WebRTC 非代理 UDP 限制** | ❌ 浏览器 STUN 易漏真实 IP | ❌ 无内置隐私策略校验 | ✅ 支持 | ✅ **接管并核验 `disable_non_proxied_udp`** |
| **重启防忘切回（自愈锁）** | ❌ 依赖人工记忆 | ❌ 临时切线后易跨会话串号 | ✅ 支持 | ✅ **浏览器启动自动回锁 `★ 启动默认` 线路** |
| **同订阅节点改名同步** | ✅ 跟随订阅 | ❌ 节点改名即断连 | ❌ 需手动重配 | ✅ **按订阅隔离的无密指纹同步改名；换服务器 IP 必告警** |
| **资源开销与费用边界** | 原生轻量 / 免费 | 原生轻量 / 免费 | 多套独立浏览器内核 / 按月付费 | **免独立浏览器内核开销（复用原生 Chrome） / MIT 开源** |

---

## 30 秒快速安装（三种方式任选）

### 前置环境
- **macOS**（已安装 **Google Chrome 120+** 与 **Clash Verge Rev**，Clash Verge 已启用全局扩展脚本 `Script.js` 且至少有一个可用订阅）。

### 方式一：终端固定版本一键安装（推荐）

打开 macOS「终端（Terminal）」，执行（默认拉取固定发布标签 `v2.0.1`，升级时自动保留 `accounts/`、`backups/` 与 `state/` 节点快照）：

```bash
curl -fsSL https://raw.githubusercontent.com/pche2020/chrome-per-profile-proxy-toolkit/v2.0.1/install.sh | bash
```

安装完成后会自动进入交互式配置向导 `./setup.sh`：

1. **选窗口**：自动列出本机 Chrome Profile（名称、物理目录与登录邮箱），输入数字编号即可；
2. **选订阅**：自动识别 Clash Verge 订阅（默认回车选中当前激活订阅）；
3. **选节点**：支持关键词过滤节点列表，输入数字编号即可绑定；
4. **生效与核验**：在 Clash Verge「订阅（Profiles）」页点击一次当前激活订阅卡片触发 `Script.js` 重载，在目标 Chrome 窗口 `chrome://extensions` 加载生成的扩展目录，确认扩展角标为绿色（无红色 `!` 控制权冲突），并在窗口内点击「🔍 核验出口 IP」完成端到端确认。

---

### 方式二：交给 AI Agent 全自动部署（Claude Code / Codex / Cursor / Antigravity）

仓库根目录内置标准 [`AGENTS.md`](AGENTS.md) 操作规范。克隆或下载本仓库后，把下面提示词发给你的 AI 编码助手：

> 请阅读本仓库根目录的 `AGENTS.md`，按阶段顺序帮我给 Chrome 窗口配置独立代理端口。先只执行阶段 A 的只读环境扫描与 `./setup.sh doctor`，把本机 Chrome Profile 列表和 Clash Verge 可用订阅/节点整理成编号表格发我挑选；等我选定编号后，先 `--dry-run` 预览差异，再执行注入、生成 v2.0.1 隔离扩展与出口核验。

---

### 方式三：Finder 原生双击 `.command` 图形向导

下载最新 [macOS Release 压缩包 (`chrome-per-profile-proxy-toolkit-macos.zip`)](https://github.com/pche2020/chrome-per-profile-proxy-toolkit/releases/latest/download/chrome-per-profile-proxy-toolkit-macos.zip) 解压，在 Finder 中双击即可：

- `Install-New-Account.command` — 原生弹窗引导绑定新 Chrome 窗口
- `Verify-Setup.command` — 只读核验本地文件、端口监听、代理隧道 HTTPS 出口与扩展登记状态
- `Refresh-Nodes.command` — 按订阅增量对比快照，自动同步同订阅改名节点（同名换服务器 IP 时告警不盲切）
- `Restore-Selected-Account.command` — 解绑所选窗口并恢复系统默认分流

---

## v2.0.1 核心机制与工程防护

### 1. 外科手术式 `Script.js` 标记块与原子事务回滚
- **零整文件覆盖**：仅维护 `// === chrome-dedicated-runtime ===` 与各窗口独立的 `// >>> chrome-dedicated:<id>` 标记块（以不可变的 Chrome 物理目录如 `default`、`profile-1` 作为规范主键，避免窗口重命名或同名覆盖）。
- **排他锁与原子回滚**：所有写操作受 `fcntl.flock` 进程互斥锁保护；写前在 `backups/`（权限 `0700`，不含订阅 URL）生成唯一备份，暂存并通过 `node --check` 语法校验后才通过 `os.replace` 原子提交，中途异常自动回滚。

### 2. MV3 隔离守卫扩展（v2.0.1）控制权校验与断流保护
- **真实控制权双向校验**：每次应用设置及监听到 `chrome.proxy.settings.onChange` / `webRTCIPHandlingPolicy.onChange` 时，主动核对 `levelOfControl === "controlled_by_this_extension"` 与实际生效 PAC。若同窗口存在其他代理扩展抢占控制权，角标立即变红 **`!`** 并在弹窗顶部高亮告警，切换失败绝不伪装成“已生效”。
- **Fail-Closed 强制 PAC**：持有代理控制权且开启 Fail-Closed 时，启用 `pacScript.mandatory = true` 并移除 `; DIRECT` 回退（仅本机回环 `localhost / 127.0.0.1 / ::1` 直连）。本地监听未启动时直接阻断该窗口常规网页请求。
- **WebRTC 非代理 UDP 限制与启动自愈锁**：启用隔离时设置 `disable_non_proxied_udp`；浏览器重启时（`onStartup`）自动恢复 `★ 启动默认` 线路。

### 3. 按订阅隔离的节点快照与异常保护
- **跨订阅严格隔离**：快照与改名匹配严格限定在原绑定 `subscription_uid` 作用域内，杜绝跨订阅同名节点串线；升级工具包时 `state/node-snapshots/` 持久保留。
- **部分订阅失败保护与 `modified` 识别**：当某份订阅临时缺失或解析失败时，自动保留该订阅上次有效快照分片而不误报节点下线；当同名节点更换了底层服务器地址（`server_changed`）时明确归入 `Modified` 告警，绝不静默漂移出口。

---

## CLI 常用运维与诊断命令

```bash
./setup.sh                        # 启动交互式数字编号绑定向导
./setup.sh --dry-run              # 仅预览绑定计划与分配端口，不修改任何文件
./setup.sh status                 # 查看已绑定窗口、端口监听与扩展状态对齐面板
./setup.sh doctor                 # 一键全面体检（语法、孤儿块、扩展抢占冲突、<72h 订阅到期预警）
./setup.sh verify [ID]            # 只读核验指定窗口的监听端口、代理内 HTTPS 出口与扩展登记
./setup.sh refresh [--dry-run]    # 扫描订阅增量变更（加 --dry-run 先预览改名同步计划）
./setup.sh restore <ID> [--dry-run] # 解绑指定窗口并恢复系统默认分流
./setup.sh self-check             # 运行离线单测与回归测试套件（不触碰真实 Chrome 与 Clash）
```

---

## 安全、隐私与适用边界（重要）

1. **零浏览器凭据读取**：仅读取 Chrome `Local State`（Profile 目录列表）及 `Preferences` / `Secure Preferences`（只读检查解包扩展及同窗口代理扩展冲突），**绝不读取 `Cookies`、`Login Data`、`Web Data` 或浏览历史**。
2. **全 HTTPS 代理隧道内出口探测**：`verify` 阶段的出口检测 **100% 强制走 HTTPS 且 100% 经由该窗口专属本地代理端口 `127.0.0.1:<port>` 发出**（优先 `cloudflare.com/cdn-cgi/trace`），绝不使用明文 HTTP，也绝不通过宿主机直连网络去第三方接口查询专属静态 IP（支持 `--no-network-check` 完全跳过联网探测）。
3. **能力边界如实说明（不作过度承诺）**：
   - **控制权前提**：若同一 Chrome Profile 内同时启用了其他具备 `proxy` 权限的扩展（如 SwitchyOmega / Webshare）、企业托管策略或命令行 `--proxy-server`，扩展控制权可能被抢占——此时角标会显示红色 `!` 且 `./setup.sh doctor` 会报错，需先禁用冲突扩展后隔离与阻断方才生效。
   - **作用层级**：PAC 规则作用于该 Chrome Profile 的常规网络请求（`regular` scope，无痕窗口默认禁用 `incognito: not_allowed`），本机回环地址（`127.0.0.1 / localhost / ::1`）按设计直连；当主动切换至 `OFF（系统默认分流）` 时，流量将交还系统代理或 TUN 虚拟网卡处理。
   - **非指纹浏览器**：本工具专注于**网络传输层代理端口隔离与非代理 WebRTC UDP 限制**，不修改 Canvas / WebGL / AudioContext / User-Agent 等浏览器硬件指纹，亦不替代上游节点自身的 IPv6 / DNS 合规配置。

---

## License

Released under the [MIT License](LICENSE).
