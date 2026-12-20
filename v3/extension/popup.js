'use strict';
const find = id => document.getElementById(id);
const routes = find('routes');
let busy = false;

async function send(cmd, id) {
  if (busy) return;
  busy = true;
  document.querySelectorAll('button').forEach(button => { button.disabled = true; });
  try {
    const state = await chrome.runtime.sendMessage({cmd, id});
    if (state.failure) throw new Error(state.failure);
    find('profile').textContent = state.profile;
    const warning = state.warnings.length > 0;
    document.querySelector('section').classList.toggle('alert', warning);
    find('status').textContent = warning ? 'Check your routing settings' : state.title;
    find('notice').textContent = state.warnings.join(' ');
    routes.replaceChildren();
    for (const route of [...state.routes, {id:'off', label:'OFF'}]) {
      const row = document.createElement('div');
      row.className = 'row';
      const label = document.createElement('div');
      label.textContent = route.label;
      const listener = document.createElement('small');
      listener.textContent = route.port ? '127.0.0.1:' + route.port : 'Use Chrome settings';
      label.append(listener);
      row.append(label);
      for (const [cmd, target, normal, selected] of [
        ['switch', state.appliedId, 'Use now', 'Policy active'],
        ['default', state.defaultId, 'Startup', '★ Startup']
      ]) {
        const button = document.createElement('button');
        const match = route.id === target;
        button.textContent = match ? selected : normal;
        button.setAttribute('aria-pressed', String(match));
        button.setAttribute('aria-label', route.label + ' · ' + normal);
        button.addEventListener('click', () => send(cmd, route.id));
        row.append(button);
      }
      routes.append(row);
    }
  } catch {
    document.querySelector('section').classList.add('alert');
    find('status').textContent = 'Could not verify Chrome settings';
    find('notice').textContent = 'Check other extensions and policies before browsing. Retry or reload this package.';
  } finally {
    busy = false;
    document.querySelectorAll('button').forEach(button => { button.disabled = false; });
  }
}
find('retry').addEventListener('click', () => send('retry'));
send('status');
