function render(state, config) {
  document.getElementById("acctTitle").textContent = config.accountLabel || config.profileName || "Chrome Profile";
  document.getElementById("acctSub").textContent = `${config.profileDir} · 重启自动恢复默认线路`;
  document.getElementById("chkFailClosed").checked = !!state.failClosed;
  document.getElementById("chkWebrtc").checked = !!state.webrtcGuard;

  const effectiveOff = state.activeId === "off" || state.forceOff;
  const pill = document.getElementById("statusPill");
  pill.textContent = effectiveOff ? "SYSTEM DEFAULT" : "ISOLATED";
  pill.className = "pill" + (effectiveOff ? " off" : "");

  document.getElementById("forceOffNotice").style.display = state.forceOff ? "block" : "none";

  const customIds = new Set((state.customEndpoints || []).map((e) => e.id));
  const listEl = document.getElementById("list");
  listEl.innerHTML = "";

  const all = [
    ...state.allEndpoints,
    {
      id: "off",
      label: "🌐 系统默认分流 (System Routing)",
      host: "System",
      port: "7890 / TUN",
      note: "暂停当前窗口独立端口绑定"
    }
  ];

  all.forEach((ep) => {
    const isActive = effectiveOff ? ep.id === "off" : state.activeId === ep.id;
    const row = document.createElement("div");
    row.className = "item" + (isActive ? " active" : "");

    const left = document.createElement("div");
    left.style.flex = "1";
    const titleEl = document.createElement("div");
    titleEl.className = "item-title";
    titleEl.textContent = ep.label;
    const subEl = document.createElement("div");
    subEl.className = "item-sub";
    subEl.textContent = `${ep.host}:${ep.port}${ep.note ? " · " + ep.note : ""}`;
    left.appendChild(titleEl);
    left.appendChild(subEl);

    left.onclick = () => {
      if (state.forceOff) return;
      chrome.runtime.sendMessage({ type: "SET_ACTIVE", id: ep.id }, (res) => {
        if (res && res.ok) render(res.state, res.config || config);
      });
    };

    const right = document.createElement("div");
    right.className = "item-actions";

    const defBtn = document.createElement("button");
    const isDef = state.defaultId === ep.id;
    defBtn.className = "btn-def" + (isDef ? " is-def" : "");
    defBtn.textContent = isDef ? "★ 默认" : "设为默认";
    defBtn.onclick = (e) => {
      e.stopPropagation();
      if (state.forceOff) return;
      chrome.runtime.sendMessage({ type: "SET_DEFAULT", id: ep.id }, (res) => {
        if (res && res.ok) render(res.state, res.config || config);
      });
    };
    right.appendChild(defBtn);

    if (customIds.has(ep.id)) {
      const delBtn = document.createElement("button");
      delBtn.className = "btn-del";
      delBtn.title = "移除自定义端口";
      delBtn.textContent = "×";
      delBtn.onclick = (e) => {
        e.stopPropagation();
        chrome.runtime.sendMessage({ type: "REMOVE_ENDPOINT", id: ep.id }, (res) => {
          if (res && res.ok) render(res.state, res.config || config);
        });
      };
      right.appendChild(delBtn);
    }

    row.appendChild(left);
    row.appendChild(right);
    listEl.appendChild(row);
  });
}

chrome.runtime.sendMessage({ type: "GET_STATE" }, (res) => {
  if (res && res.ok) render(res.state, res.config);
});

document.getElementById("chkFailClosed").onchange = (e) => {
  chrome.runtime.sendMessage({ type: "TOGGLE_GUARD", failClosed: e.target.checked }, (res) => {
    if (res && res.ok) render(res.state, res.config);
  });
};

document.getElementById("chkWebrtc").onchange = (e) => {
  chrome.runtime.sendMessage({ type: "TOGGLE_GUARD", webrtcGuard: e.target.checked }, (res) => {
    if (res && res.ok) render(res.state, res.config);
  });
};

document.getElementById("btnCheckIp").onclick = () => {
  chrome.tabs.create({ url: "https://ipinfo.io" });
};

document.getElementById("btnRefresh").onclick = () => {
  chrome.runtime.reload();
};

document.getElementById("btnShowAdd").onclick = () => {
  const box = document.getElementById("addBox");
  box.style.display = box.style.display === "block" ? "none" : "block";
};

document.getElementById("btnSaveAdd").onclick = () => {
  const label = document.getElementById("inLabel").value.trim();
  const badge = (document.getElementById("inBadge").value.trim() || "ON").toUpperCase();
  const port = parseInt(document.getElementById("inPort").value.trim(), 10);
  const scheme = document.getElementById("inScheme").value;
  if (!label || !port || port < 1024 || port > 65535) return;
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
  chrome.runtime.sendMessage({ type: "ADD_ENDPOINT", endpoint: ep }, (res) => {
    if (res && res.ok) {
      document.getElementById("addBox").style.display = "none";
      document.getElementById("inLabel").value = "";
      document.getElementById("inBadge").value = "";
      document.getElementById("inPort").value = "";
      render(res.state, res.config);
    }
  });
};
