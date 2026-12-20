'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = name => fs.readFileSync(path.join(__dirname, '..', 'extension', name), 'utf8');
const config = {id:'alpha', defaultRoute:'a', routes:[
  {id:'a', label:'Route A', port:18081}, {id:'b', label:'Route B', port:18082}
]};
const event = () => ({addListener(fn) { this.fire = fn; }});
function setting() {
  return {
    levelOfControl: 'controllable_by_this_extension', onChange: event(),
    async get() { return {value:this.value, levelOfControl:this.levelOfControl}; },
    async set(details) {
      if (this.fail) throw new Error('simulated failure');
      assert.equal(details.scope, 'regular');
      this.value = details.value;
      this.levelOfControl = 'controlled_by_this_extension';
    },
    async clear() {
      this.value = undefined;
      this.levelOfControl = 'controllable_by_this_extension';
    }
  };
}
function session(cfg = config, saved = {}) {
  const proxy = setting(), rtc = setting(), badge = {};
  const runtime = {id:'test', onStartup:event(), onInstalled:event(), onMessage:event()};
  const chrome = {runtime, proxy:{settings:proxy}, privacy:{network:{webRTCIPHandlingPolicy:rtc}},
    storage:{local:{async get() { return {...saved}; }, async set(obj) { Object.assign(saved, obj); }}},
    action:{setBadgeText({text}) {badge.text = text;}, setTitle(){}, setBadgeBackgroundColor(){}}};
  vm.runInNewContext(source('background.js'), {chrome, PROFILE_CONFIG:cfg, importScripts(){}});
  const send = (cmd,id) => new Promise(resolve => {
    const reply = runtime.onMessage.fire({cmd,id},{id:'test'}, resolve);
    assert.equal(reply, true);
  });
  const resolveHost = host => vm.runInNewContext(proxy.value.pacScript.data +
    ';FindProxyForURL("",host)',{host});
  return {proxy, rtc, badge, saved, runtime, send, resolveHost,
    install:()=>runtime.onInstalled.fire(), startup:()=>runtime.onStartup.fire()};
}

test('minimal MV3 package and bundled demo load', async () => {
  const manifest = JSON.parse(source('manifest.json'));
  assert.equal(manifest.manifest_version, 3);
  assert.equal(manifest.host_permissions, undefined);
  assert.deepEqual(manifest.permissions.sort(), ['privacy','proxy','storage']);
  new vm.Script(source('popup.js'));
  const demo = {};
  vm.runInNewContext(source('config.js'), demo);
  const s = session(demo.PROFILE_CONFIG);
  assert.equal((await s.install()).warnings.length, 0);
});
test('mandatory loopback-only PAC applies to non-loopback names and WebRTC policy is managed', async () => {
  const s = session(); await s.install();
  assert.equal(s.proxy.value.pacScript.mandatory,true);
  for (const host of ['localhost','127.0.0.1','::1','[::1]']) assert.equal(s.resolveHost(host),'DIRECT');
  for (const host of ['localhost.example','127.0.0.1.example','example.test','intranet','10.0.0.1'])
    assert.equal(s.resolveHost(host),'PROXY 127.0.0.1:18081');
  assert.equal(s.rtc.value,'disable_non_proxied_udp');
});
test('temporary route and default persist independently across updates and startup',async () => {
  const s = session(); await s.install(); await s.send('switch','b');
  assert.equal(s.saved.defaultId,'a');
  assert.equal(s.saved.activeId,'b');
  const update = session({...config,defaultRoute:'off'},s.saved);
  await update.install();
  assert.equal(update.resolveHost('example.test'),'PROXY 127.0.0.1:18082');
  await update.startup();
  assert.equal(update.resolveHost('example.test'),'PROXY 127.0.0.1:18081');
  await update.send('default','off');
  assert.equal(update.saved.activeId,'a');
  await update.startup();
  assert.equal(update.proxy.value,undefined);
  assert.equal(update.rtc.value,undefined);
});
test('saved OFF survives a template change; explicit release clears both settings',async () => {
  const s = session(config,{defaultId:'off',activeId:'off'});
  await s.install(); assert.equal(s.proxy.value,undefined);
  await s.send('switch','a'); await s.send('switch','off');
  assert.equal(s.proxy.value,undefined); assert.equal(s.rtc.value,undefined);
});
test('missing active route blocks without silently changing IDs and recovers after repair',async () => {
  const s = session({...config,routes:config.routes.slice(0,1)},{activeId:'b',defaultId:'b'});
  const status = await s.install();
  assert.match(status.title,/missing/);
  assert.throws(()=>s.resolveHost('example.test'),/blocked/);
  assert.equal(s.resolveHost('localhost'),'DIRECT');
  assert.equal(s.saved.activeId,'b');
  const repaired = session(config,s.saved); await repaired.startup();
  assert.equal(repaired.resolveHost('example.test'),'PROXY 127.0.0.1:18082');
});
test('malformed package, port injection, duplicate IDs, wrong profile fail closed in PAC',async () => {
  for (const cfg of [null, {...config,routes:[config.routes[0],config.routes[0]]},
    ...[0,65536,1.2,'18081; DIRECT'].map(port => ({...config,routes:[{...config.routes[0],port}]}))]) {
    const s=session(cfg); await s.install();
    assert.throws(()=>s.resolveHost('example.test'),/blocked/);
  }
  const s=session(config,{profileId:'other',activeId:'a',defaultId:'a'});
  assert.match((await s.install()).title,/Profile changed/);
  assert.throws(()=>s.resolveHost('example.test'),/blocked/);
});
test('ownership loss and startup errors are visible; no successful badge on conflicts',async () => {
  const s=session(); s.proxy.levelOfControl='controlled_by_other_extensions';
  assert.match((await s.install()).title,/No proxy control/);
  assert.equal(s.proxy.value,undefined);
  const t=session(); t.rtc.levelOfControl='not_controllable';
  assert.ok((await t.install()).warnings.some(w=>w.includes('WebRTC')));
  assert.throws(()=>t.resolveHost('example.test'),/blocked/);
  const u=session(); u.proxy.fail=true;
  assert.match((await u.startup()).failure,/settings error/);
  assert.equal(u.badge.text,'!');
});
test('invalid message cannot change routes and switch events execute in order',async()=>{
  const s=session(); await s.install();
  assert.equal(s.runtime.onMessage.fire({cmd:'switch',id:'b'},{id:'other'},()=>assert.fail()),undefined);
  await s.send('switch','unknown'); assert.equal(s.saved.activeId,'a');
  await Promise.all([s.send('switch','b'),s.send('switch','off'),s.send('switch','a')]);
  assert.equal(s.saved.activeId,'a');
});

test('failed switch does not persist a requested route or claim it is applied',async()=>{
  const s=session(); await s.install();
  s.proxy.fail=true;
  assert.ok((await s.send('switch','b')).failure);
  assert.equal(s.saved.activeId,'a');
  s.proxy.fail=false;
  s.proxy.levelOfControl='controlled_by_other_extensions';
  const status=await s.send('switch','b');
  assert.equal(status.activeId,'a');
  assert.equal(status.requestedId,'b');
  assert.equal(status.appliedId,null);
  assert.equal(s.saved.activeId,'a');
  s.proxy.levelOfControl='controllable_by_this_extension';
  assert.equal((await s.send('switch','b')).appliedId,'b');
});
test('losing privacy control exposes an unverified effective state',async()=>{
  const s=session(); await s.install();
  s.rtc.levelOfControl='controlled_by_other_extensions';
  const status=await s.send('status');
  assert.equal(status.appliedId,null);
  assert.ok(status.warnings.some(w=>w.includes('WebRTC')));
});
