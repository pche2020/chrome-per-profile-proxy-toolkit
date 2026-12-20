'use strict';

// Keep the worker alive even if a generated config file is missing or malformed.
try { importScripts('config.js'); } catch { /* invalid configuration below */ }
const validId = value => typeof value === 'string' && /^[a-z][a-z0-9_-]{0,31}$/.test(value);

function validate(config) {
  if (!config || !validId(config.id) || !Array.isArray(config.routes)) return null;
  const routes = new Map();
  for (const row of config.routes) {
    if (!row || !validId(row.id) || row.id === 'off' || routes.has(row.id) ||
        typeof row.label !== 'string' || !row.label.trim() || [...row.label].length > 48 ||
        /[\x00-\x1f\x7f]/.test(row.label) || !Number.isInteger(row.port) ||
        row.port < 1 || row.port > 65535) return null;
    routes.set(row.id, {id: row.id, label: row.label, port: row.port});
  }
  if (config.defaultRoute !== 'off' && !routes.has(config.defaultRoute)) return null;
  return {id: config.id, first: config.defaultRoute, routes};
}

const config = validate(globalThis.PROFILE_CONFIG);
const proxy = chrome.proxy.settings;
const rtc = chrome.privacy.network.webRTCIPHandlingPolicy;
const rtcPolicy = 'disable_non_proxied_udp';
const owned = 'controlled_by_this_extension';
const canSet = value => [owned, 'controllable_by_this_extension'].includes(value.levelOfControl);
const allowed = id => id === 'off' || Boolean(config?.routes.has(id));
const ownKey = (obj, key) => Object.prototype.hasOwnProperty.call(obj, key);

// A missing route is an error. Never substitute a different country, the system
// proxy, or an assumed unused port. A mandatory PAC failure rejects the request.
function proxyConfig(route) {
  const decision = route
    ? 'return "PROXY 127.0.0.1:' + route.port + '";'
    : 'throw new Error("Local route blocked");';
  const data = 'function FindProxyForURL(url,host){' +
    'if(host==="localhost"||host==="127.0.0.1"||host==="::1"||host==="[::1]")return "DIRECT";' +
    decision + '}';
  return {mode: 'pac_script', pacScript: {mandatory: true, data}};
}

async function readState() {
  const saved = await chrome.storage.local.get(['profileId', 'activeId', 'defaultId']);
  const mismatch = ownKey(saved, 'profileId') && saved.profileId !== config?.id;
  const read = (key, initial) => !ownKey(saved, key) ? initial :
    (validId(saved[key]) ? saved[key] : '!invalid');
  const defaultId = read('defaultId', config?.first ?? '!invalid');
  return {profileId: config?.id, activeId: read('activeId', defaultId), defaultId, mismatch};
}

function selection(state) {
  if (state.mismatch) return {error: 'Profile changed. Check the generated package before using it.'};
  if (state.activeId === 'off') return {off: true};
  if (!config) return {error: 'Invalid or missing config.js. Repair the package and reload.'};
  const route = config.routes.get(state.activeId);
  if (!route) return {error: 'Saved route is missing. Restore it or choose another route.'};
  return {route};
}

async function apply(state) {
  const {off, route} = selection(state);
  if (off) {
    // Remove only this extension's overrides. Do not force a system-wide value.
    await Promise.all([proxy.clear({scope: 'regular'}), rtc.clear({scope: 'regular'})]);
    return;
  }
  if (!canSet(await proxy.get({}))) return;
  // Install the blocking policy first, including when the privacy API fails.
  await proxy.set({value: proxyConfig(null), scope: 'regular'});
  if (canSet(await rtc.get({}))) await rtc.set({value: rtcPolicy, scope: 'regular'});
  const privacy = await rtc.get({});
  if (route && privacy.levelOfControl === owned && privacy.value === rtcPolicy) {
    await proxy.set({value: proxyConfig(route), scope: 'regular'});
  }
}

async function inspect(state) {
  const {route, off, error} = selection(state);
  const [p, w] = await Promise.all([proxy.get({}), rtc.get({})]);
  const warnings = [];
  if (!config) warnings.push('Package configuration is missing or invalid.');
  if (!allowed(state.defaultId)) warnings.push('Startup route missing. Startup will request a block.');
  if (error) warnings.push(error);
  if (off) {
    if (p.levelOfControl === owned || w.levelOfControl === owned) warnings.push('Release incomplete. Retry OFF.');
    if (!canSet(p)) warnings.push('Another extension or policy controls the proxy.');
  } else {
    if (p.levelOfControl !== owned) warnings.push('No proxy control. Blocking cannot be guaranteed.');
    else if (p.value?.mode !== 'pac_script' || p.value.pacScript?.mandatory !== true ||
             p.value.pacScript?.data !== proxyConfig(route).pacScript.data)
      warnings.push('Expected proxy policy is not active. Check settings before browsing.');
    if (w.levelOfControl !== owned || w.value !== rtcPolicy)
      warnings.push('WebRTC policy unavailable. Check Chrome policies or other extensions.');
  }
  const title = warnings[0] || (off ? 'OFF · Chrome settings released' : route.label + ' · PAC installed');
  await mark(warnings.length ? '!' : off ? 'OFF' : route.id.toUpperCase().slice(0, 4), title,
    warnings.length ? '#9e3325' : off ? '#536370' : '#126656');
  return {profile: config?.id ?? 'Invalid', routes: [...(config?.routes.values() ?? [])],
    activeId: state.activeId, appliedId: warnings.length ? null : state.activeId,
    defaultId: state.defaultId, title, warnings};
}

async function mark(text, title, color) {
  await Promise.all([chrome.action.setBadgeText({text}), chrome.action.setTitle({title}),
    chrome.action.setBadgeBackgroundColor({color})]);
}

async function run(cmd, id) {
  const state = await readState();
  if (cmd === 'status') return inspect(state);
  if (cmd === 'startup') state.activeId = state.defaultId;
  if (cmd === 'switch' || cmd === 'default') {
    if (!allowed(id)) return inspect(state);
    if (state.mismatch) {
      // Do not transfer a previous profile's choices to a different profile.
      state.mismatch = false;
      state.activeId = state.defaultId = '!invalid';
    }
    if (cmd === 'switch') state.activeId = id;
    else state.defaultId = id;
  }
  if (cmd !== 'default' || state.activeId === '!invalid') await apply(state);
  const result = await inspect(state);
  // Persist a requested switch only after Chrome confirms the expected policy.
  // A failed switch may have left a blocking PAC installed. Never call it active.
  if (cmd === 'switch' && result.warnings.length) {
    const previous = await readState();
    return {...result, requestedId: state.activeId, activeId: previous.activeId};
  }
  if (!state.mismatch && config) {
    await chrome.storage.local.set({profileId: config.id, activeId: state.activeId,
      defaultId: state.defaultId});
  }
  return result;
}

// Serialize lifecycle, popup and control-change events to avoid racing switches.
let pending = Promise.resolve();
function schedule(cmd, id) {
  pending = pending.then(() => run(cmd, id)).catch(async () => {
    const message = 'Chrome settings error. Verify control before browsing, then retry.';
    try { await mark('!', message, '#9e3325'); } catch { /* worker unavailable */ }
    return {failure: message};
  });
  return pending;
}
chrome.runtime.onStartup.addListener(() => schedule('startup'));
chrome.runtime.onInstalled.addListener(() => schedule('install'));
chrome.runtime.onMessage.addListener((msg, sender, respond) => {
  if (sender.id !== chrome.runtime.id || !['status','switch','default','retry'].includes(msg?.cmd)) return;
  schedule(msg.cmd, msg.id).then(respond);
  return true;
});
proxy.onChange.addListener(() => schedule('status'));
rtc.onChange.addListener(() => schedule('status'));
