// Chrome Per-Profile Proxy Guard v2.0 (MV3 Service Worker)
importScripts("config.js");

async function getState() {
  const data = await chrome.storage.local.get([
    "activeId",
    "defaultId",
    "customEndpoints",
    "failClosed",
    "webrtcGuard",
    "lastForceOff"
  ]);
  const custom = Array.isArray(data.customEndpoints) ? data.customEndpoints : [];
  const allEndpoints = [...ACCOUNT_CONFIG.endpoints, ...custom];

  let defaultId = data.defaultId || ACCOUNT_CONFIG.defaultEndpointId || "dedicated-primary";
  let activeId = data.activeId || defaultId;

  // Sync when Disable-Restore-Defaults or Enable toggles forceOff on disk
  if (ACCOUNT_CONFIG.forceOff) {
    activeId = "off";
  } else if (data.lastForceOff === true && activeId === "off") {
    defaultId = ACCOUNT_CONFIG.defaultEndpointId || "dedicated-primary";
    activeId = defaultId;
    await chrome.storage.local.set({ defaultId, activeId, lastForceOff: false });
  }

  if (data.lastForceOff !== ACCOUNT_CONFIG.forceOff) {
    await chrome.storage.local.set({ lastForceOff: !!ACCOUNT_CONFIG.forceOff });
  }

  const failClosed = data.failClosed !== undefined
    ? data.failClosed
    : (ACCOUNT_CONFIG.failClosedDefault !== false);
  const webrtcGuard = data.webrtcGuard !== undefined
    ? data.webrtcGuard
    : (ACCOUNT_CONFIG.webrtcGuardDefault !== false);

  return {
    activeId,
    defaultId,
    customEndpoints: custom,
    allEndpoints,
    failClosed,
    webrtcGuard,
    forceOff: !!ACCOUNT_CONFIG.forceOff
  };
}

function buildPacScript(ep, failClosed) {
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

async function applySettings() {
  const state = await getState();
  const effectiveOff = state.activeId === "off" || state.forceOff;

  // 1. WebRTC non-proxied UDP leak protection
  if (chrome.privacy && chrome.privacy.network && chrome.privacy.network.webRTCIPHandlingPolicy) {
    chrome.privacy.network.webRTCIPHandlingPolicy.set({
      value: state.webrtcGuard && !effectiveOff
        ? "disable_non_proxied_udp"
        : "default"
    });
  }

  // 2. Per-profile proxy isolation policy
  if (effectiveOff) {
    await chrome.proxy.settings.clear({ scope: "regular" });
    await chrome.action.setBadgeText({ text: "OFF" });
    await chrome.action.setBadgeBackgroundColor({ color: "#64748b" });
    return state;
  }

  const target = state.allEndpoints.find((e) => e.id === state.activeId) || state.allEndpoints[0];
  if (!target) {
    await chrome.proxy.settings.clear({ scope: "regular" });
    await chrome.action.setBadgeText({ text: "OFF" });
    await chrome.action.setBadgeBackgroundColor({ color: "#64748b" });
    return state;
  }

  const pac = buildPacScript(target, state.failClosed);
  await chrome.proxy.settings.set({
    value: {
      mode: "pac_script",
      pacScript: { data: pac, mandatory: !!state.failClosed }
    },
    scope: "regular"
  });
  await chrome.action.setBadgeText({ text: target.badge || "ON" });
  await chrome.action.setBadgeBackgroundColor({ color: target.color || "#16a34a" });
  return state;
}

chrome.runtime.onInstalled.addListener(async () => {
  const cur = await chrome.storage.local.get(["activeId", "defaultId"]);
  if (!cur.defaultId) {
    const initId = ACCOUNT_CONFIG.forceOff ? "off" : (ACCOUNT_CONFIG.defaultEndpointId || "dedicated-primary");
    await chrome.storage.local.set({
      defaultId: ACCOUNT_CONFIG.defaultEndpointId || "dedicated-primary",
      activeId: initId,
      failClosed: ACCOUNT_CONFIG.failClosedDefault !== false,
      webrtcGuard: ACCOUNT_CONFIG.webrtcGuardDefault !== false,
      lastForceOff: !!ACCOUNT_CONFIG.forceOff
    });
  }
  await applySettings();
});

chrome.runtime.onStartup.addListener(async () => {
  const cur = await chrome.storage.local.get(["defaultId", "resetToDefaultOnStartup"]);
  const resetOnStart = cur.resetToDefaultOnStartup !== undefined
    ? cur.resetToDefaultOnStartup
    : (ACCOUNT_CONFIG.resetToDefaultOnStartup !== false);
  if (resetOnStart && !ACCOUNT_CONFIG.forceOff) {
    const defId = cur.defaultId || ACCOUNT_CONFIG.defaultEndpointId || "dedicated-primary";
    await chrome.storage.local.set({ activeId: defId });
  }
  await applySettings();
});

chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  (async () => {
    if (msg.type === "GET_STATE") {
      const s = await applySettings();
      sendResponse({ ok: true, state: s, config: ACCOUNT_CONFIG });
    } else if (msg.type === "SET_ACTIVE") {
      await chrome.storage.local.set({ activeId: msg.id });
      const s = await applySettings();
      sendResponse({ ok: true, state: s, config: ACCOUNT_CONFIG });
    } else if (msg.type === "SET_DEFAULT") {
      await chrome.storage.local.set({ defaultId: msg.id, activeId: msg.id });
      const s = await applySettings();
      sendResponse({ ok: true, state: s, config: ACCOUNT_CONFIG });
    } else if (msg.type === "TOGGLE_GUARD") {
      const patch = {};
      if (msg.failClosed !== undefined) patch.failClosed = !!msg.failClosed;
      if (msg.webrtcGuard !== undefined) patch.webrtcGuard = !!msg.webrtcGuard;
      await chrome.storage.local.set(patch);
      const s = await applySettings();
      sendResponse({ ok: true, state: s, config: ACCOUNT_CONFIG });
    } else if (msg.type === "ADD_ENDPOINT") {
      const cur = await chrome.storage.local.get(["customEndpoints"]);
      const list = Array.isArray(cur.customEndpoints) ? cur.customEndpoints : [];
      const filtered = list.filter((e) => e.id !== msg.endpoint.id);
      filtered.push(msg.endpoint);
      await chrome.storage.local.set({ customEndpoints: filtered, activeId: msg.endpoint.id });
      const s = await applySettings();
      sendResponse({ ok: true, state: s, config: ACCOUNT_CONFIG });
    } else if (msg.type === "REMOVE_ENDPOINT") {
      const cur = await chrome.storage.local.get(["customEndpoints", "activeId", "defaultId"]);
      const list = (cur.customEndpoints || []).filter((e) => e.id !== msg.id);
      const fallback = ACCOUNT_CONFIG.defaultEndpointId || "dedicated-primary";
      const nextPatch = { customEndpoints: list };
      if (cur.activeId === msg.id) nextPatch.activeId = fallback;
      if (cur.defaultId === msg.id) nextPatch.defaultId = fallback;
      await chrome.storage.local.set(nextPatch);
      const s = await applySettings();
      sendResponse({ ok: true, state: s, config: ACCOUNT_CONFIG });
    }
  })();
  return true;
});

applySettings();
