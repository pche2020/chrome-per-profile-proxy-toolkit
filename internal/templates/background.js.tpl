'use strict';
// Chrome Per-Profile Proxy Guard v2.0.1 (MV3 Service Worker)
// Combines v2 MIXED (SOCKS5+HTTP) listener routing with V3 control-ownership verification,
// fail-closed invalid-config protection, and serialized non-persisting failed switches.

try {
  importScripts("config.js");
} catch (_err) {
  // Handled below by validateConfig() -> fail-closed blocking PAC + '!' badge.
}

const OWNED = "controlled_by_this_extension";
const CONTROLLABLE = "controllable_by_this_extension";
const RTC_POLICY = "disable_non_proxied_udp";
const RESERVED_CLASH_PORTS = new Set([7890, 7895, 7898, 7899, 9097]);

function canControl(details) {
  return Boolean(details && (details.levelOfControl === OWNED || details.levelOfControl === CONTROLLABLE));
}

function validateEndpoint(ep) {
  if (!ep || typeof ep !== "object") return null;
  const id = typeof ep.id === "string" ? ep.id.trim() : "";
  if (!id || id === "off" || id.length > 64 || !/^[A-Za-z0-9._-]+$/.test(id)) return null;
  const port = Number(ep.port);
  if (!Number.isInteger(port) || port < 1 || port > 65535) return null;
  const host = typeof ep.host === "string" ? ep.host.trim() : "127.0.0.1";
  if (host !== "127.0.0.1" && host !== "localhost") return null;
  const label = typeof ep.label === "string" && ep.label.trim() ? ep.label.trim().slice(0, 80) : `Port ${port}`;
  const scheme = ["MIXED", "SOCKS5", "PROXY"].includes(ep.scheme) ? ep.scheme : "MIXED";
  const badge = typeof ep.badge === "string" && ep.badge.trim() ? ep.badge.trim().slice(0, 4).toUpperCase() : "ON";
  const color = typeof ep.color === "string" && ep.color.trim() ? ep.color.trim() : "#16a34a";
  const note = typeof ep.note === "string" ? ep.note.slice(0, 80) : "";
  return { id, label, badge, color, scheme, host, port, note };
}

function validateConfig(raw) {
  if (!raw || typeof raw !== "object") return null;
  const accountId = typeof raw.accountId === "string" ? raw.accountId.trim() : "";
  if (!accountId || !/^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$/.test(accountId)) return null;
  if (!Array.isArray(raw.endpoints) || raw.endpoints.length === 0) return null;
  const endpoints = [];
  const seenIds = new Set();
  for (const item of raw.endpoints) {
    const clean = validateEndpoint(item);
    if (!clean || seenIds.has(clean.id)) return null;
    seenIds.add(clean.id);
    endpoints.push(clean);
  }
  const defaultEndpointId = typeof raw.defaultEndpointId === "string" ? raw.defaultEndpointId : endpoints[0].id;
  if (defaultEndpointId !== "off" && !seenIds.has(defaultEndpointId)) return null;
  return {
    accountId,
    profileName: typeof raw.profileName === "string" ? raw.profileName : accountId,
    profileDir: typeof raw.profileDir === "string" ? raw.profileDir : "Default",
    accountLabel: typeof raw.accountLabel === "string" ? raw.accountLabel : accountId,
    defaultEndpointId,
    forceOff: Boolean(raw.forceOff),
    failClosedDefault: raw.failClosedDefault !== false,
    webrtcGuardDefault: raw.webrtcGuardDefault !== false,
    resetToDefaultOnStartup: raw.resetToDefaultOnStartup !== false,
    endpoints
  };
}

const RAW_ACCOUNT_CONFIG =
  typeof ACCOUNT_CONFIG !== "undefined" ? ACCOUNT_CONFIG : globalThis.ACCOUNT_CONFIG;
const VALID_CONFIG = validateConfig(RAW_ACCOUNT_CONFIG);

function buildBlockingPac(reason) {
  const safeReason = String(reason || "Local route blocked").replace(/[^A-Za-z0-9 .:_/-]/g, "");
  return `function FindProxyForURL(url, host) {
  if (host === "127.0.0.1" || host === "localhost" || host === "::1" || host === "[::1]") {
    return "DIRECT";
  }
  throw new Error("${safeReason}");
}`;
}

function buildPacScript(ep, failClosed) {
  if (!ep) {
    return buildBlockingPac("Proxy Guard: missing endpoint");
  }
  let proxyToken = `PROXY ${ep.host}:${ep.port}`;
  if (ep.scheme === "MIXED") {
    proxyToken = `SOCKS5 ${ep.host}:${ep.port}; PROXY ${ep.host}:${ep.port}`;
  } else if (ep.scheme === "SOCKS5") {
    proxyToken = `SOCKS5 ${ep.host}:${ep.port}; SOCKS ${ep.host}:${ep.port}`;
  }
  const tail = failClosed ? "" : "; DIRECT";
  return `function FindProxyForURL(url, host) {
  if (host === "127.0.0.1" || host === "localhost" || host === "::1" || host === "[::1]") {
    return "DIRECT";
  }
  return "${proxyToken}${tail}";
}`;
}

async function setBadge(text, color, title) {
  const tasks = [
    chrome.action.setBadgeText({ text }),
    chrome.action.setBadgeBackgroundColor({ color })
  ];
  if (chrome.action.setTitle && title) {
    tasks.push(chrome.action.setTitle({ title }));
  }
  await Promise.all(tasks);
}

async function readState() {
  const data = await chrome.storage.local.get([
    "accountId",
    "activeId",
    "defaultId",
    "customEndpoints",
    "failClosed",
    "webrtcGuard",
    "lastForceOff",
    "resetToDefaultOnStartup"
  ]);

  if (!VALID_CONFIG) {
    return {
      invalidConfig: true,
      accountMismatch: false,
      activeId: "!invalid",
      defaultId: "!invalid",
      customEndpoints: [],
      allEndpoints: [],
      failClosed: true,
      webrtcGuard: true,
      forceOff: false,
      resetToDefaultOnStartup: true
    };
  }

  const accountMismatch = Boolean(data.accountId && data.accountId !== VALID_CONFIG.accountId);
  const rawCustom = (!accountMismatch && Array.isArray(data.customEndpoints)) ? data.customEndpoints : [];
  const custom = [];
  const seen = new Set(VALID_CONFIG.endpoints.map((e) => e.id));
  for (const item of rawCustom) {
    const clean = validateEndpoint(item);
    if (clean && !seen.has(clean.id)) {
      seen.add(clean.id);
      custom.push(clean);
    }
  }
  const allEndpoints = [...VALID_CONFIG.endpoints, ...custom];

  let defaultId = (!accountMismatch && data.defaultId) ? data.defaultId : VALID_CONFIG.defaultEndpointId;
  if (defaultId !== "off" && !seen.has(defaultId)) {
    defaultId = VALID_CONFIG.defaultEndpointId;
  }
  let activeId = (!accountMismatch && data.activeId) ? data.activeId : defaultId;

  if (VALID_CONFIG.forceOff) {
    activeId = "off";
  } else if (!accountMismatch && data.lastForceOff === true && activeId === "off") {
    defaultId = VALID_CONFIG.defaultEndpointId || "dedicated-primary";
    activeId = defaultId;
    await chrome.storage.local.set({
      accountId: VALID_CONFIG.accountId,
      defaultId,
      activeId,
      lastForceOff: false
    });
  }

  if (data.lastForceOff !== VALID_CONFIG.forceOff || accountMismatch || !data.accountId) {
    await chrome.storage.local.set({
      accountId: VALID_CONFIG.accountId,
      lastForceOff: Boolean(VALID_CONFIG.forceOff),
      ...(accountMismatch ? { customEndpoints: [], defaultId, activeId } : {})
    });
  }

  const failClosed = data.failClosed !== undefined ? Boolean(data.failClosed) : VALID_CONFIG.failClosedDefault;
  const webrtcGuard = data.webrtcGuard !== undefined ? Boolean(data.webrtcGuard) : VALID_CONFIG.webrtcGuardDefault;
  const resetToDefaultOnStartup = data.resetToDefaultOnStartup !== undefined
    ? Boolean(data.resetToDefaultOnStartup)
    : VALID_CONFIG.resetToDefaultOnStartup;

  return {
    invalidConfig: false,
    accountMismatch,
    activeId,
    defaultId,
    customEndpoints: custom,
    allEndpoints,
    failClosed,
    webrtcGuard,
    forceOff: VALID_CONFIG.forceOff,
    resetToDefaultOnStartup
  };
}

async function applyToChrome(state) {
  const proxyApi = chrome.proxy && chrome.proxy.settings;
  const rtcApi = chrome.privacy && chrome.privacy.network && chrome.privacy.network.webRTCIPHandlingPolicy;

  if (state.invalidConfig) {
    if (proxyApi) {
      const pCur = await proxyApi.get({});
      if (canControl(pCur)) {
        await proxyApi.set({
          value: { mode: "pac_script", pacScript: { data: buildBlockingPac("Invalid config.js"), mandatory: true } },
          scope: "regular"
        });
      }
    }
    return;
  }

  const effectiveOff = state.activeId === "off" || state.forceOff;
  if (effectiveOff) {
    const tasks = [];
    if (proxyApi) {
      const pCur = await proxyApi.get({});
      if (canControl(pCur)) tasks.push(proxyApi.clear({ scope: "regular" }));
    }
    if (rtcApi) {
      const wCur = await rtcApi.get({});
      if (canControl(wCur)) {
        if (typeof rtcApi.clear === "function") {
          tasks.push(rtcApi.clear({ scope: "regular" }));
        } else {
          tasks.push(rtcApi.set({ value: "default", scope: "regular" }));
        }
      }
    }
    await Promise.all(tasks);
    return;
  }

  const target = state.allEndpoints.find((e) => e.id === state.activeId);
  if (!proxyApi) return;
  const pCur = await proxyApi.get({});
  if (!canControl(pCur)) return;

  if (!target) {
    // Missing saved endpoint -> fail closed rather than silently picking another line or leaking direct!
    await proxyApi.set({
      value: { mode: "pac_script", pacScript: { data: buildBlockingPac("Saved route missing"), mandatory: true } },
      scope: "regular"
    });
    return;
  }

  if (state.failClosed) {
    await proxyApi.set({
      value: { mode: "pac_script", pacScript: { data: buildBlockingPac("Applying guard policy"), mandatory: true } },
      scope: "regular"
    });
  }

  if (rtcApi) {
    const wCur = await rtcApi.get({});
    if (canControl(wCur)) {
      if (state.webrtcGuard) {
        await rtcApi.set({ value: RTC_POLICY, scope: "regular" });
      } else if (typeof rtcApi.clear === "function") {
        await rtcApi.clear({ scope: "regular" });
      } else {
        await rtcApi.set({ value: "default", scope: "regular" });
      }
    }
  }

  const pac = buildPacScript(target, state.failClosed);
  await proxyApi.set({
    value: {
      mode: "pac_script",
      pacScript: { data: pac, mandatory: Boolean(state.failClosed) }
    },
    scope: "regular"
  });
}

async function inspectChrome(state) {
  const proxyApi = chrome.proxy && chrome.proxy.settings;
  const rtcApi = chrome.privacy && chrome.privacy.network && chrome.privacy.network.webRTCIPHandlingPolicy;
  const p = proxyApi ? await proxyApi.get({}) : { levelOfControl: "not_controllable" };
  const w = rtcApi ? await rtcApi.get({}) : { levelOfControl: "not_controllable" };
  const warnings = [];

  if (state.invalidConfig || !VALID_CONFIG) {
    warnings.push("配置损坏或缺失 (config.js invalid) — 已触发阻断保护，请重新生成扩展。");
    await setBadge("!", "#dc2626", warnings[0]);
    return {
      ...state,
      appliedId: null,
      controlOk: false,
      proxyLevelOfControl: p.levelOfControl || "unknown",
      webrtcLevelOfControl: w.levelOfControl || "unknown",
      warnings
    };
  }

  const effectiveOff = state.activeId === "off" || state.forceOff;
  if (effectiveOff) {
    if (p.levelOfControl === OWNED) {
      warnings.push("代理释放未完成，请再次点击切换至系统默认分流。");
    } else if (!canControl(p)) {
      warnings.push("当前窗口代理正被其他扩展或浏览器策略接管 (" + (p.levelOfControl || "conflict") + ")。");
    }
    const badgeText = warnings.length ? "!" : "OFF";
    const badgeColor = warnings.length ? "#dc2626" : "#64748b";
    const title = warnings[0] || `${VALID_CONFIG.profileName} · 系统默认分流 (OFF)`;
    await setBadge(badgeText, badgeColor, title);
    return {
      ...state,
      appliedId: warnings.length ? null : "off",
      controlOk: warnings.length === 0,
      proxyLevelOfControl: p.levelOfControl || "unknown",
      webrtcLevelOfControl: w.levelOfControl || "unknown",
      warnings
    };
  }

  const target = state.allEndpoints.find((e) => e.id === state.activeId);
  if (!target) {
    warnings.push("当前选定的端口线路不存在 — 已阻断外部请求，请重新选择有效线路。");
  } else {
    const expectedPac = buildPacScript(target, state.failClosed);
    if (p.levelOfControl !== OWNED) {
      warnings.push("代理控制权已被其他扩展或策略抢占 (" + (p.levelOfControl || "lost") + ")，隔离与断流保护未生效！请禁用同窗口其他代理扩展。");
    } else if (
      !p.value ||
      p.value.mode !== "pac_script" ||
      !p.value.pacScript ||
      Boolean(p.value.pacScript.mandatory) !== Boolean(state.failClosed) ||
      p.value.pacScript.data !== expectedPac
    ) {
      warnings.push("Chrome 实际生效的 PAC 策略与预期不一致，请点击「重载状态」并在浏览前核验出口。");
    }
  }

  if (state.webrtcGuard) {
    if (w.levelOfControl !== OWNED || w.value !== RTC_POLICY) {
      warnings.push("WebRTC 防泄漏策略未能接管 (" + (w.levelOfControl || "unavailable") + ")，请检查其他隐私/代理扩展冲突。");
    }
  }

  if (warnings.length > 0) {
    await setBadge("!", "#dc2626", warnings[0]);
    return {
      ...state,
      appliedId: null,
      controlOk: false,
      proxyLevelOfControl: p.levelOfControl || "unknown",
      webrtcLevelOfControl: w.levelOfControl || "unknown",
      warnings
    };
  }

  const title = `${VALID_CONFIG.profileName} · ${target.label} (127.0.0.1:${target.port})`;
  await setBadge(target.badge || "ON", target.color || "#16a34a", title);
  return {
    ...state,
    appliedId: target.id,
    controlOk: true,
    proxyLevelOfControl: p.levelOfControl || OWNED,
    webrtcLevelOfControl: w.levelOfControl || OWNED,
    warnings: []
  };
}

async function handleAction(msg) {
  const type = msg && msg.type ? msg.type : "SYNC";
  const prevState = await readState();

  if (type === "INSPECT_ONLY") {
    return { ok: true, state: await inspectChrome(prevState), config: VALID_CONFIG };
  }

  if (type === "STARTUP") {
    if (!prevState.invalidConfig && prevState.resetToDefaultOnStartup && !prevState.forceOff) {
      prevState.activeId = prevState.defaultId;
      await chrome.storage.local.set({ activeId: prevState.defaultId });
    }
    await applyToChrome(prevState);
    const inspected = await inspectChrome(prevState);
    return { ok: inspected.warnings.length === 0, state: inspected, config: VALID_CONFIG };
  }

  if (type === "INSTALL") {
    if (!prevState.invalidConfig) {
      const cur = await chrome.storage.local.get(["defaultId", "accountId"]);
      if (!cur.defaultId || cur.accountId !== VALID_CONFIG.accountId) {
        const initId = VALID_CONFIG.forceOff ? "off" : VALID_CONFIG.defaultEndpointId;
        await chrome.storage.local.set({
          accountId: VALID_CONFIG.accountId,
          defaultId: VALID_CONFIG.defaultEndpointId,
          activeId: initId,
          failClosed: VALID_CONFIG.failClosedDefault,
          webrtcGuard: VALID_CONFIG.webrtcGuardDefault,
          lastForceOff: VALID_CONFIG.forceOff
        });
      }
    }
    const fresh = await readState();
    await applyToChrome(fresh);
    const inspected = await inspectChrome(fresh);
    return { ok: inspected.warnings.length === 0, state: inspected, config: VALID_CONFIG };
  }

  if (type === "GET_STATE") {
    await applyToChrome(prevState);
    const inspected = await inspectChrome(prevState);
    return { ok: true, state: inspected, config: VALID_CONFIG };
  }

  if (prevState.invalidConfig || !VALID_CONFIG) {
    const inspected = await inspectChrome(prevState);
    return { ok: false, error: inspected.warnings[0], state: inspected, config: null };
  }

  if (type === "SET_ACTIVE" || type === "SET_DEFAULT") {
    if (prevState.forceOff) {
      const inspected = await inspectChrome(prevState);
      return { ok: false, error: "当前窗口已被还原脚本锁定为系统默认网络，请先运行 Enable.command。", state: inspected, config: VALID_CONFIG };
    }
    const wantId = typeof msg.id === "string" ? msg.id : "";
    const exists = wantId === "off" || prevState.allEndpoints.some((e) => e.id === wantId);
    if (!exists) {
      const inspected = await inspectChrome(prevState);
      return { ok: false, error: "目标端口线路不存在。", state: inspected, config: VALID_CONFIG };
    }
    const candidate = {
      ...prevState,
      activeId: wantId,
      defaultId: type === "SET_DEFAULT" ? wantId : prevState.defaultId
    };
    await applyToChrome(candidate);
    const inspected = await inspectChrome(candidate);
    if (inspected.warnings.length > 0) {
      // Do NOT persist failed switch to storage (prevents claiming new route is active when control is lost)!
      await applyToChrome(prevState);
      const rolledBack = await inspectChrome(prevState);
      return {
        ok: false,
        error: inspected.warnings.join(" "),
        requestedId: wantId,
        state: { ...rolledBack, warnings: inspected.warnings, appliedId: null, controlOk: false },
        config: VALID_CONFIG
      };
    }
    const patch = { accountId: VALID_CONFIG.accountId, activeId: wantId };
    if (type === "SET_DEFAULT") patch.defaultId = wantId;
    await chrome.storage.local.set(patch);
    return { ok: true, state: inspected, config: VALID_CONFIG };
  }

  if (type === "TOGGLE_GUARD") {
    const candidate = {
      ...prevState,
      failClosed: msg.failClosed !== undefined ? Boolean(msg.failClosed) : prevState.failClosed,
      webrtcGuard: msg.webrtcGuard !== undefined ? Boolean(msg.webrtcGuard) : prevState.webrtcGuard
    };
    await chrome.storage.local.set({
      failClosed: candidate.failClosed,
      webrtcGuard: candidate.webrtcGuard
    });
    await applyToChrome(candidate);
    const inspected = await inspectChrome(candidate);
    return { ok: inspected.warnings.length === 0, error: inspected.warnings[0] || "", state: inspected, config: VALID_CONFIG };
  }

  if (type === "ADD_ENDPOINT") {
    const clean = validateEndpoint(msg.endpoint);
    if (!clean) {
      const inspected = await inspectChrome(prevState);
      return { ok: false, error: "端口参数无效：请填写名称与 1024–65535 之间的本地整数端口。", state: inspected, config: VALID_CONFIG };
    }
    if (RESERVED_CLASH_PORTS.has(clean.port)) {
      const inspected = await inspectChrome(prevState);
      return { ok: false, error: `端口 ${clean.port} 是 Clash 核心主端口，请使用 17801–17999 独立监听端口。`, state: inspected, config: VALID_CONFIG };
    }
    const list = prevState.customEndpoints.filter((e) => e.id !== clean.id && e.port !== clean.port);
    list.push(clean);
    const candidate = {
      ...prevState,
      customEndpoints: list,
      allEndpoints: [...VALID_CONFIG.endpoints, ...list],
      activeId: clean.id
    };
    await applyToChrome(candidate);
    const inspected = await inspectChrome(candidate);
    if (inspected.warnings.length > 0) {
      await applyToChrome(prevState);
      return { ok: false, error: inspected.warnings.join(" "), state: inspected, config: VALID_CONFIG };
    }
    await chrome.storage.local.set({ customEndpoints: list, activeId: clean.id });
    return { ok: true, state: inspected, config: VALID_CONFIG };
  }

  if (type === "REMOVE_ENDPOINT") {
    const targetId = typeof msg.id === "string" ? msg.id : "";
    const list = prevState.customEndpoints.filter((e) => e.id !== targetId);
    const fallback = VALID_CONFIG.defaultEndpointId || "dedicated-primary";
    const nextActive = prevState.activeId === targetId ? fallback : prevState.activeId;
    const nextDefault = prevState.defaultId === targetId ? fallback : prevState.defaultId;
    await chrome.storage.local.set({
      customEndpoints: list,
      activeId: nextActive,
      defaultId: nextDefault
    });
    const updated = await readState();
    await applyToChrome(updated);
    const inspected = await inspectChrome(updated);
    return { ok: inspected.warnings.length === 0, state: inspected, config: VALID_CONFIG };
  }

  const inspected = await inspectChrome(prevState);
  return { ok: true, state: inspected, config: VALID_CONFIG };
}

// Serialize all lifecycle, popup, and control-change operations to eliminate race conditions.
let queue = Promise.resolve();
function schedule(msg) {
  queue = queue
    .then(() => handleAction(msg))
    .catch(async (err) => {
      const errMsg = "Chrome 代理设置异常：" + (err && err.message ? err.message : "请检查扩展控制权后重试");
      try {
        await setBadge("!", "#dc2626", errMsg);
      } catch (_ignore) {}
      return { ok: false, error: errMsg, failure: errMsg };
    });
  return queue;
}

chrome.runtime.onInstalled.addListener(() => {
  schedule({ type: "INSTALL" });
});

chrome.runtime.onStartup.addListener(() => {
  schedule({ type: "STARTUP" });
});

chrome.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (sender && sender.id && chrome.runtime.id && sender.id !== chrome.runtime.id) {
    return false;
  }
  schedule(msg || { type: "GET_STATE" }).then(sendResponse);
  return true;
});

if (chrome.proxy && chrome.proxy.settings && chrome.proxy.settings.onChange) {
  chrome.proxy.settings.onChange.addListener(() => {
    schedule({ type: "INSPECT_ONLY" });
  });
}

if (
  chrome.privacy &&
  chrome.privacy.network &&
  chrome.privacy.network.webRTCIPHandlingPolicy &&
  chrome.privacy.network.webRTCIPHandlingPolicy.onChange
) {
  chrome.privacy.network.webRTCIPHandlingPolicy.onChange.addListener(() => {
    schedule({ type: "INSPECT_ONLY" });
  });
}

schedule({ type: "GET_STATE" });
