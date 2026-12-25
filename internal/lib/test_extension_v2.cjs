'use strict';
// Node VM unit tests for Chrome Per-Profile Proxy Guard MV3 v2.0.1 Service Worker & Popup syntax.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const TPL_DIR = path.join(__dirname, '..', 'templates');
const bgSource = fs.readFileSync(path.join(TPL_DIR, 'background.js.tpl'), 'utf8');
const popupSource = fs.readFileSync(path.join(TPL_DIR, 'popup.js'), 'utf8');

const sampleConfig = {
  accountId: 'profile-1',
  profileName: 'Work',
  profileDir: 'Profile 1',
  accountLabel: 'Work (work@example.com)',
  defaultEndpointId: 'dedicated-primary',
  forceOff: false,
  failClosedDefault: true,
  webrtcGuardDefault: true,
  resetToDefaultOnStartup: true,
  endpoints: [
    {
      id: 'dedicated-primary',
      label: '🔒 US Dedicated 01',
      badge: 'WO',
      color: '#16a34a',
      scheme: 'MIXED',
      host: '127.0.0.1',
      port: 17801,
      note: 'Dedicated Listener'
    }
  ]
};

function makeEvent() {
  return {
    listeners: [],
    addListener(fn) { this.listeners.push(fn); },
    async fire(...args) {
      let last;
      for (const fn of this.listeners) {
        last = await fn(...args);
      }
      return last;
    }
  };
}

function makeSetting() {
  return {
    levelOfControl: 'controllable_by_this_extension',
    value: undefined,
    failSet: false,
    onChange: makeEvent(),
    async get() { return { value: this.value, levelOfControl: this.levelOfControl }; },
    async set(details) {
      if (this.failSet) throw new Error('simulated chrome.proxy error');
      assert.equal(details.scope, 'regular');
      this.value = details.value;
      this.levelOfControl = 'controlled_by_this_extension';
    },
    async clear(details) {
      assert.equal(details.scope, 'regular');
      this.value = undefined;
      this.levelOfControl = 'controllable_by_this_extension';
    }
  };
}

function createHarness(cfg = sampleConfig, initialStorage = {}) {
  const saved = { ...initialStorage };
  const proxy = makeSetting();
  const rtc = makeSetting();
  const badge = { text: '', color: '', title: '' };
  const runtime = {
    id: 'guard-ext-id',
    onInstalled: makeEvent(),
    onStartup: makeEvent(),
    onMessage: makeEvent()
  };
  const chrome = {
    runtime,
    proxy: { settings: proxy },
    privacy: { network: { webRTCIPHandlingPolicy: rtc } },
    storage: {
      local: {
        async get(keys) {
          if (!Array.isArray(keys)) return { ...saved };
          const out = {};
          for (const k of keys) {
            if (Object.prototype.hasOwnProperty.call(saved, k)) out[k] = saved[k];
          }
          return out;
        },
        async set(patch) { Object.assign(saved, patch); }
      }
    },
    action: {
      async setBadgeText({ text }) { badge.text = text; },
      async setBadgeBackgroundColor({ color }) { badge.color = color; },
      async setTitle({ title }) { badge.title = title; }
    }
  };

  const vmCtx = vm.createContext({
    chrome,
    importScripts(file) {
      if (file === 'config.js' && cfg !== null) {
        // Reproduce real V8 lexical top-level `const ACCOUNT_CONFIG = ...` (NOT assigned to globalThis)
        vm.runInContext(`const ACCOUNT_CONFIG = ${JSON.stringify(cfg)};`, vmCtx);
      }
    }
  });
  vm.runInContext(bgSource, vmCtx);

  const send = (msg, senderId = 'guard-ext-id') =>
    new Promise((resolve) => {
      const fn = runtime.onMessage.listeners[0];
      const keepOpen = fn(msg, { id: senderId }, resolve);
      if (keepOpen === false) resolve(undefined);
    });

  const evalPac = (host) =>
    vm.runInNewContext(proxy.value.pacScript.data + '; FindProxyForURL("https://" + host + "/", host);', { host });

  return { proxy, rtc, badge, saved, runtime, send, evalPac };
}

test('popup.js parses cleanly and MIXED mandatory PAC + WebRTC guard activate on install', async () => {
  new vm.Script(popupSource);
  const h = createHarness();
  const res = await h.send({ type: 'GET_STATE' });
  assert.equal(res.ok, true);
  assert.equal(res.state.controlOk, true);
  assert.equal(res.state.appliedId, 'dedicated-primary');
  assert.equal(h.badge.text, 'WO');
  assert.equal(h.proxy.value.pacScript.mandatory, true);
  assert.equal(h.evalPac('localhost'), 'DIRECT');
  assert.equal(h.evalPac('127.0.0.1'), 'DIRECT');
  assert.equal(h.evalPac('example.com'), 'SOCKS5 127.0.0.1:17801; PROXY 127.0.0.1:17801');
  assert.equal(h.rtc.value, 'disable_non_proxied_udp');
});

test('competing extension hijacking proxy control triggers red "!" badge and prevents persisting failed switches', async () => {
  const h = createHarness();
  await h.send({ type: 'ADD_ENDPOINT', endpoint: { id: 'custom-17802', label: 'Line B', badge: 'L2', scheme: 'MIXED', host: '127.0.0.1', port: 17802 } });
  await h.send({ type: 'SET_ACTIVE', id: 'dedicated-primary' });
  assert.equal(h.saved.activeId, 'dedicated-primary');

  // Another extension hijacks proxy settings!
  h.proxy.levelOfControl = 'controlled_by_other_extensions';
  await h.proxy.onChange.fire({});
  const st = await h.send({ type: 'INSPECT_ONLY' });
  assert.equal(h.badge.text, '!');
  assert.equal(h.badge.color, '#dc2626');
  assert.equal(st.state.controlOk, false);
  assert.equal(st.state.appliedId, null);

  // Attempting to switch to custom-17802 while hijacked MUST fail and MUST NOT persist custom-17802 as active!
  const sw = await h.send({ type: 'SET_ACTIVE', id: 'custom-17802' });
  assert.equal(sw.ok, false);
  assert.equal(h.saved.activeId, 'dedicated-primary');
});

test('malformed or missing config.js fails closed with blocking PAC and red "!" badge', async () => {
  const h = createHarness(null);
  const res = await h.send({ type: 'GET_STATE' });
  assert.equal(res.state.controlOk, false);
  assert.equal(h.badge.text, '!');
  assert.equal(h.proxy.value.pacScript.mandatory, true);
  assert.equal(h.evalPac('127.0.0.1'), 'DIRECT');
  assert.throws(() => h.evalPac('chatgpt.com'), /Invalid config/);
});

test('rejects Clash main ports in ADD_ENDPOINT and resets to Startup default on browser launch', async () => {
  const h = createHarness();
  await h.send({ type: 'GET_STATE' });
  const bad = await h.send({ type: 'ADD_ENDPOINT', endpoint: { id: 'custom-7890', label: 'Bad', port: 7890 } });
  assert.equal(bad.ok, false);
  assert.match(bad.error, /7890/);

  const good = await h.send({ type: 'ADD_ENDPOINT', endpoint: { id: 'custom-17809', label: 'Temp', badge: 'TP', port: 17809 } });
  assert.equal(good.ok, true);
  assert.equal(h.evalPac('example.org'), 'SOCKS5 127.0.0.1:17809; PROXY 127.0.0.1:17809');

  // Browser restart resets activeId back to defaultEndpointId (17801)
  await h.runtime.onStartup.fire();
  await h.send({ type: 'INSPECT_ONLY' });
  assert.equal(h.evalPac('example.org'), 'SOCKS5 127.0.0.1:17801; PROXY 127.0.0.1:17801');

  // Switching to OFF releases both proxy and WebRTC overrides cleanly
  const off = await h.send({ type: 'SET_ACTIVE', id: 'off' });
  assert.equal(off.ok, true);
  assert.equal(h.proxy.value, undefined);
  assert.equal(h.rtc.value, undefined);
  assert.equal(h.badge.text, 'OFF');
});
