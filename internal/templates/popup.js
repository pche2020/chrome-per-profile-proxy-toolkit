'use strict';

let currentConfig = null;
let busy = false;

function showError(msg) {
  const el = document.getElementById("errorNotice");
  if (!msg) {
    el.style.display = "none";
    el.textContent = "";
    return;
  }
  el.textContent = "⚠️ " + msg;
  el.style.display = "block";
}

function showAddError(msg) {
  const el = document.getElementById("addError");
  if (!msg) {
    el.style.display = "none";
    el.textContent = "";
    return;
  }
  el.textContent = msg;
  el.style.display = "block";
}

function setBusy(flag) {
  busy = flag;
  document.querySelectorAll("button, input, select").forEach((el) => {
    el.disabled = flag;
  });
}

function sendAction(payload, onSuccess) {
  if (busy) return;
  setBusy(true);
  chrome.runtime.sendMessage(payload, (res) => {
    setBusy(false);
    const lastErr = chrome.runtime.lastError;
    if (lastErr) {
      showError("无法连接扩展后台 Service Worker (" + lastErr.message + ")，请点击「重新校验」或在 chrome://extensions 重载扩展。");
      const pill = document.getElementById("statusPill");
      pill.textContent = "ERROR (!)";
      pill.className = "pill danger";
      return;
    }
    if (!res) {
      showError("扩展后台未返回状态，请检查浏览器扩展权限。");
      return;
    }
    if (res.config) currentConfig = res.config;
    if (res.state) render(res.state, res.config || currentConfig, res.error || "");
    if (!res.ok && res.error) {
      showError(res.error);
      return;
    }
    if (typeof onSuccess === "function") onSuccess(res);
  });
}

function render(state, config, transientError) {
  const cfg = config || { accountLabel: "Invalid Config", profileDir: "Unknown" };
  document.getElementById("acctTitle").textContent = cfg.accountLabel || cfg.profileName || "Chrome Profile";
  document.getElementById("acctSub").textContent = `${cfg.profileDir || "Profile"} · 重启自动恢复 ★ 默认线路`;
  document.getElementById("chkFailClosed").checked = Boolean(state.failClosed);
  document.getElementById("chkWebrtc").checked = Boolean(state.webrtcGuard);

  const warnings = Array.isArray(state.warnings) ? state.warnings : [];
  const hasWarning = warnings.length > 0 || Boolean(transientError);
  const effectiveOff = state.activeId === "off" || state.forceOff;

  const pill = document.getElementById("statusPill");
  if (hasWarning) {
    pill.textContent = "ALERT (!)";
    pill.className = "pill danger";
    showError(transientError || warnings.join(" "));
  } else if (effectiveOff) {
    pill.textContent = "SYSTEM DEFAULT";
    pill.className = "pill off";
    showError("");
  } else {
    pill.textContent = "POLICY ACTIVE";
    pill.className = "pill";
    showError("");
  }

  document.getElementById("forceOffNotice").style.display = state.forceOff ? "block" : "none";

  const customIds = new Set((state.customEndpoints || []).map((e) => e.id));
  const listEl = document.getElementById("list");
  listEl.replaceChildren();

  const all = [
    ...(state.allEndpoints || []),
    {
      id: "off",
      label: "🌐 系统默认分流 (System Routing)",
      host: "System",
      port: "7890 / TUN",
      note: "释放本窗口独立代理覆盖"
    }
  ];

  all.forEach((ep) => {
    const isVerifiedActive = state.appliedId === ep.id;
    const isSelectedButUnverified = !isVerifiedActive && (effectiveOff ? ep.id === "off" : state.activeId === ep.id);
    const row = document.createElement("div");
    row.className = "item" + (isVerifiedActive ? " active" : (isSelectedButUnverified ? " unverified" : ""));

    const left = document.createElement("div");
    left.style.flex = "1";
    const titleEl = document.createElement("div");
    titleEl.className = "item-title";
    const statusSuffix = isVerifiedActive ? " · 已生效" : (isSelectedButUnverified ? " · 未生效(!)" : "");
    titleEl.textContent = ep.label + statusSuffix;
    const subEl = document.createElement("div");
    subEl.className = "item-sub";
    subEl.textContent = `${ep.host}:${ep.port}${ep.note ? " · " + ep.note : ""}`;
    left.appendChild(titleEl);
    left.appendChild(subEl);

    left.onclick = () => {
      if (state.forceOff) {
        showError("当前窗口已被还原脚本锁定为系统默认网络，请先运行 Enable.command。");
        return;
      }
      sendAction({ type: "SET_ACTIVE", id: ep.id });
    };

    const right = document.createElement("div");
    right.className = "item-actions";

    const defBtn = document.createElement("button");
    const isDef = state.defaultId === ep.id;
    defBtn.className = "btn-def" + (isDef ? " is-def" : "");
    defBtn.textContent = isDef ? "★ 启动默认" : "设为默认";
    defBtn.onclick = (e) => {
      e.stopPropagation();
      if (state.forceOff) {
        showError("当前窗口已被还原脚本锁定为系统默认网络，请先运行 Enable.command。");
        return;
      }
      sendAction({ type: "SET_DEFAULT", id: ep.id });
    };
    right.appendChild(defBtn);

    if (customIds.has(ep.id)) {
      const delBtn = document.createElement("button");
      delBtn.className = "btn-del";
      delBtn.title = "移除自定义端口";
      delBtn.textContent = "×";
      delBtn.onclick = (e) => {
        e.stopPropagation();
        sendAction({ type: "REMOVE_ENDPOINT", id: ep.id });
      };
      right.appendChild(delBtn);
    }

    row.appendChild(left);
    row.appendChild(right);
    listEl.appendChild(row);
  });
}

document.getElementById("chkFailClosed").onchange = (e) => {
  sendAction({ type: "TOGGLE_GUARD", failClosed: e.target.checked });
};

document.getElementById("chkWebrtc").onchange = (e) => {
  sendAction({ type: "TOGGLE_GUARD", webrtcGuard: e.target.checked });
};

document.getElementById("btnCheckIp").onclick = () => {
  chrome.tabs.create({ url: "https://www.cloudflare.com/cdn-cgi/trace" });
};

document.getElementById("btnRefresh").onclick = () => {
  sendAction({ type: "GET_STATE" });
};

document.getElementById("btnShowAdd").onclick = () => {
  const box = document.getElementById("addBox");
  showAddError("");
  box.style.display = box.style.display === "block" ? "none" : "block";
};

document.getElementById("btnSaveAdd").onclick = () => {
  showAddError("");
  const label = document.getElementById("inLabel").value.trim();
  const badge = (document.getElementById("inBadge").value.trim() || "ON").toUpperCase();
  const portRaw = document.getElementById("inPort").value.trim();
  const port = Number(portRaw);
  const scheme = document.getElementById("inScheme").value;
  if (!label) {
    showAddError("请输入线路名称。");
    return;
  }
  if (!portRaw || !Number.isInteger(port) || port < 1024 || port > 65535) {
    showAddError("请输入 1024–65535 之间的整数端口号（推荐 17801–17999）。");
    return;
  }
  if ([7890, 7895, 7898, 7899, 9097].includes(port)) {
    showAddError(`端口 ${port} 是 Clash 核心主端口，请使用 17801–17999 独立监听端口。`);
    return;
  }
  const ep = {
    id: "custom-" + port,
    label,
    badge,
    color: "#0284c7",
    scheme,
    host: "127.0.0.1",
    port,
    note: "自定义本地端口"
  };
  sendAction({ type: "ADD_ENDPOINT", endpoint: ep }, () => {
    document.getElementById("addBox").style.display = "none";
    document.getElementById("inLabel").value = "";
    document.getElementById("inBadge").value = "";
    document.getElementById("inPort").value = "";
  });
};

sendAction({ type: "GET_STATE" });
