# Chrome Per-Profile Proxy Toolkit · v2.0

<p align="center">
  <img src="assets/banner.png" alt="Chrome Per-Profile Proxy Toolkit v2.0 Architecture" width="100%" />
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-v2.0.0-2563eb?style=flat-square" alt="Version 2.0.0" />
  <img src="https://img.shields.io/badge/platform-macOS-0f172a?style=flat-square&logo=apple" alt="macOS" />
  <img src="https://img.shields.io/badge/client-Clash%20Verge%20Rev-0284c7?style=flat-square" alt="Clash Verge Rev" />
  <img src="https://img.shields.io/badge/extension-Manifest%20V3-16a34a?style=flat-square&logo=googlechrome&logoColor=white" alt="Chrome MV3" />
  <img src="https://img.shields.io/badge/license-MIT-64748b?style=flat-square" alt="MIT License" />
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English Documentation</a> · <a href="AGENTS.md">AI Agent 自动部署规范</a> · <a href="HOW-IT-WORKS.md">底层原理</a>
</p>

---

**Chrome Per-Profile Proxy Toolkit** 是一套面向 macOS 的本地浏览器多窗口网络硬隔离工具。它通过外科手术式标记块在 **Clash Verge (Rev)** 中为指定的 **Google Chrome Profile** 建立独立本地回环监听端口（`127.0.0.1:17801–17999`），并自动生成配套的 **Manifest V3 隔离守卫扩展（v2.0）**。

整个过程**不修改 macOS 系统全局代理、不触碰 TUN 虚拟网卡、不篡改订阅规则文件（`Merge.yaml`），也不影响其他 Chrome 窗口的原有分流与网速**。

---

## 核心特性与方案对比

| 评估维度 | 全局切换代理节点 | 常规 PAC 代理切换扩展 | 商业指纹浏览器 | 本工具包 (`v2.0`) |
| :--- | :--- | :--- | :--- | :--- |
| **单窗口独立出口 IP** | ❌ 所有窗口同时切线 | ⚠️ 需手动维护端口与规则 | ✅ 支持 | ✅ **每个 Profile 独立本地端口硬绑定** |
| **Fail-Closed 断流防裸奔** | ❌ 客户端退出即本机直连 | ❌ 端口不可达常自动回退 `DIRECT` | ⚠️ 视配置而定 | ✅ **默认开启：端口异常直接阻断，零真实 IP 暴露** |
| **WebRTC UDP 旁路防泄漏** | ❌ 浏览器 STUN 易漏真实 IP | ❌ 无内置隐私网络策略 | ✅ 支持 | ✅ **自动接管 `disable_non_proxied_udp`** |
| **重启防忘切回（自愈锁）** | ❌ 依赖人工记忆 | ❌ 临时切线后极易跨会话串号 | ✅ 支持 | ✅ **浏览器每次启动自动回锁 `★ 默认` 线路** |
| **节点改名自动对齐** | ✅ 跟随订阅 | ❌ 节点改名即断连 | ❌ 需手动重配 | ✅ **基于节点无密指纹自动识别改名并同步** |
| **资源开销与费用边界** | 原生轻量 / 免费 | 原生轻量 / 免费 | 独立内核臃肿 / 按月付费 | **原生 Chrome 零额外内存开销 / MIT 免费开源** |

---

## 30 秒快速安装（三种方式任选）

### 前置环境
- **macOS**（已安装 **Google Chrome** 与 **Clash Verge Rev**，且 Clash Verge 中至少有一个可用节点订阅）。

### 方式一：终端一行命令安装（推荐）

打开 macOS「终端（Terminal）」，粘贴执行：

```bash
curl -fsSL https://raw.githubusercontent.com/pche2020/chrome-per-profile-proxy-toolkit/main/install.sh | bash
```

脚本会自动将工具包部署至 `~/Applications/Chrome-Per-Profile-Proxy-Toolkit`（升级时自动保留已有 `accounts/` 与 `backups/`），并直接启动交互式编号配置向导 `./setup.sh`：

1. **选窗口**：自动列出本机全部 Chrome Profile（含名称、目录与登录邮箱），输入数字编号即可；
2. **选订阅**：自动识别当前激活的 Clash Verge 订阅（默认回车即选）；
3. **选节点**：支持输入任意关键词筛选节点列表，输入数字编号即可绑定（无需手动复制含 Emoji 或特殊竖线的长节点名）；
4. **一键生效**：在 Clash Verge「订阅（Profiles）」页点一下当前订阅卡片刷新监听端口，并在自动弹出的目标 Chrome 窗口 `chrome://extensions` 中拖入扩展目录，按回车即可完成出口 IP 实测验收。

---

### 方式二：交给 AI Agent 全自动部署（Claude Code / Codex / Cursor / Antigravity）

仓库根目录内置标准 [`AGENTS.md`](AGENTS.md) 操作规范。克隆或下载本仓库后，把下面这段提示词直接发给你的 AI 编码助手：

> 请阅读本仓库根目录的 `AGENTS.md`，按阶段顺序帮我给 Chrome 窗口配置独立代理端口。先只执行阶段 A 的只读环境扫描，把本机 Chrome Profile 列表和 Clash Verge 可用订阅/节点整理成编号表格发我挑选；等我选定编号后，再执行注入、生成 v2.0 隔离扩展与出口 IP 验收。

---

### 方式三：Finder 原生双击 `.command` 图形向导

如果不习惯命令行，可直接下载最新 [macOS Release 压缩包 (`chrome-per-profile-proxy-toolkit-macos.zip`)](https://github.com/pche2020/chrome-per-profile-proxy-toolkit/releases/latest/download/chrome-per-profile-proxy-toolkit-macos.zip) 解压，在 Finder 中双击根目录脚本即可通过原生弹窗完成操作：

- `Install-New-Account.command` — 弹窗引导绑定新 Chrome 窗口
- `Verify-Setup.command` — 只读验收端口监听、真实出口 IP 与扩展启用状态
- `Refresh-Nodes.command` — 增量对比订阅变更，自动同步改名节点
- `Restore-Selected-Account.command` — 仅解绑所选窗口并恢复系统默认分流

---

## v2.0 架构机制说明

```
Google Chrome (macOS)                     Clash Verge Rev (Local Loopback)          Outbound
┌──────────────────────────────┐          ┌──────────────────────────────┐
│ Profile 01 (Work)            │  PAC     │ Listener: 127.0.0.1:17801    │
│ └─ MV3 Guard v2.0            ├─────────►│ type: mixed (SOCKS5 + HTTP)  ├────────► Dedicated Node A
│    • Fail-Closed Mandatory   │          └──────────────────────────────┘
│    • WebRTC Non-Proxied Block│
└──────────────────────────────┘          ┌──────────────────────────────┐
┌──────────────────────────────┐  PAC     │ Listener: 127.0.0.1:17802    │
│ Profile 02 (Creator)         ├─────────►│ type: mixed (SOCKS5 + HTTP)  ├────────► Dedicated Node B
│ └─ MV3 Guard v2.0            │          └──────────────────────────────┘
└──────────────────────────────┘
┌──────────────────────────────┐          ┌──────────────────────────────┐
│ Profile 03 (Daily)           ├─────────►│ System Proxy / 7890 / TUN    ├────────► Standard Rules
│ └─ No Guard Extension        │          └──────────────────────────────┘
└──────────────────────────────┘
```

### 1. 外科手术式 `Script.js` 标记块注入
工具包**绝不整文件覆盖** Clash Verge 的全局扩展脚本 `Script.js`，也不会触碰 `Merge.yaml`。所有配置均以独立注释边界写入：
- 运行时入口：`// === chrome-dedicated-runtime ===`（若用户原本定义了自定义 `main(config, profileName)`，会自动无损托管为 `__user_main` 先执行）；
- 单窗口配置块：`// >>> chrome-dedicated:<id>` ... `// <<< chrome-dedicated:<id>`。解绑某个窗口时仅精确移除该 ID 对应的标记块。
- 每次写入前自动在本地 `backups/<timestamp>/` 生成带 `SHA256SUMS` 的快照备份。

### 2. MV3 隔离守卫扩展（v2.0）四重防护
每个绑定的 Chrome Profile 会在 `accounts/<id>/chrome-extension/` 下生成专属的 Manifest V3 扩展：
- **Fail-Closed 断流防裸奔（默认开启）**：启用 `pacScript.mandatory = true` 并移除 `; DIRECT` 回退分支。当 Clash Verge 未启动或本地专属端口未监听时，该窗口直接阻断联网，杜绝回退本机网络导致真实公网 IP 裸奔（可在扩展弹窗内随时手动开关）。
- **WebRTC 防 UDP 旁路泄漏（默认开启）**：自动设置 `chrome.privacy.network.webRTCIPHandlingPolicy = "disable_non_proxied_udp"`，拦截绕过代理隧道的 STUN/ICE 真实 IP 探测。
- **启动态默认线路自愈锁**：在扩展弹窗中支持一键临时切换至「系统默认分流」或自定义备用端口；浏览器下次冷启动（`chrome.runtime.onStartup`）时自动切回标星 `★ 默认` 的专属端口，防止忘记切回引发跨会话串线。
- **弹窗内动态端口扩展与一键验真**：无需重跑脚本，可在扩展弹窗内直接添加新的本地 Clash 端口，或一键打开 `ipinfo.io` 核验当前窗口出口。

### 3. 节点指纹校验与防静默漂移
订阅机场常因倍率调整或维护修改节点显示名称。执行 `./setup.sh refresh`（或 `Refresh-Nodes.command`）时：
- 工具包通过**无密结构指纹**（协议类型 + 服务器地址 + 端口 + 非敏感传输参数哈希）识别“同一台服务器仅改名”的情况，自动更新本地配置与 `Script.js`；
- 若原节点服务器已从所有订阅中下线，工具包**绝不擅自替你切换到其他服务器**，而是明确告警提示你重新指定节点，确保固定 IP 场景下的严谨性。

---

## CLI 常用运维命令

在工具包目录（默认 `~/Applications/Chrome-Per-Profile-Proxy-Toolkit`）下执行：

```bash
./setup.sh                  # 启动交互式数字编号绑定向导
./setup.sh status           # 查看所有已绑定 Chrome 窗口、端口与 Script.js 状态
./setup.sh verify           # 只读实测所有/指定窗口的端口监听、出口 IP 与扩展加载状态
./setup.sh refresh          # 扫描订阅增量变更并自动修复同名/改名节点
./setup.sh restore <ID>     # 解绑指定窗口，移除其监听端口并恢复系统默认分流
./setup.sh self-check       # 运行离线单元测试套件（不触碰本机真实 Chrome 与 Clash 配置）
```

支持纯命令行非交互调用（适合脚本化批量管理或 AI Agent 调用）：

```bash
./internal/install-account.sh \
  --profile-dir 'Profile 1' \
  --subscription 'Primary-Subscription' \
  --node 'Exact Outbound Node Name' \
  --port 17801 \
  --noninteractive \
  --overwrite
```

---

## 仓库结构

```text
chrome-per-profile-proxy-toolkit/
├── install.sh                         # 一行命令远程安装与升级引导脚本
├── setup.sh                           # 终端交互式编号配置向导与日常运维 CLI
├── AGENTS.md                          # AI Agent 全自动分阶段部署与验收规范
├── README.md                          # 中文工程文档（当前文件）
├── README.en.md                       # 英文工程文档
├── GUIDE.md                           # 图形界面分步操作与排障手册
├── HOW-IT-WORKS.md                    # 架构细节、端口分配与安全边界说明
├── CHANGELOG.md                       # 版本演进记录
├── Install-New-Account.command        # Finder 双击入口：绑定新窗口
├── Verify-Setup.command               # Finder 双击入口：只读全链路验收
├── Refresh-Nodes.command              # Finder 双击入口：订阅增量刷新与改名同步
├── Restore-Selected-Account.command   # Finder 双击入口：单窗口解绑还原
├── assets/
│   └── banner.png                     # 架构拓扑横幅
├── examples/
│   └── params-template.txt            # 参数化批量安装模板
└── internal/
    ├── install-account.sh             # 核心安装引擎（支持 CLI 参数与 GUI 双模式）
    ├── verify-setup.sh                # 端口 + 出口 IP + MV3 扩展状态校验器
    ├── refresh-nodes.sh               # 无密节点快照对比与指纹改名同步器
    ├── restore-selected-account.sh    # 单窗口无损回滚器
    ├── self-check.sh                  # 离线自动化单元测试套件
    ├── templates/                     # MV3 隔离守卫扩展 v2.0 模板（Popup + Service Worker）
    └── lib/                           # YAML 解析、Script.js AST 级标记编辑与单测
```

---

## 安全与隐私边界

1. **零浏览器凭据读取**：工具包仅读取 Chrome `Local State`（获取 Profile 目录与显示名映射）及 `Preferences` / `Secure Preferences`（只读校验解包扩展是否已启用），**绝不读取 `Cookies`、`Login Data`、`Web Data` 或任何浏览历史**。
2. **零云端通信与遥测**：除验收阶段通过本地专属代理端口请求 `api.ipify.org` / `ip-api.com` 核实出口 IP 外，所有配置解析均在本地离线完成。
3. **敏感产物本地隔离**：生成的账号目录 `accounts/`（权限 `700`）、节点片段 `block.js`（权限 `600`）与本地备份 `backups/` 均已在 `.gitignore` 中严格排除。提交 PR 或分享日志时，请勿上传上述本地运行时目录。
4. **适用边界说明**：本工具包专注于**网络传输层出口 IP 硬隔离与防泄漏**（本地独立端口、Fail-Closed 断流保护、WebRTC UDP 封锁），不修改浏览器 Canvas / WebGL / AudioContext 等硬件设备指纹。

---

## License

Released under the [MIT License](LICENSE).
