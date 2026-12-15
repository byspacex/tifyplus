import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';
import { unzipSync, strFromU8 } from 'fflate';

const archive = unzipSync(await readFile('dist/downloads/TifyPlus-Desktop.zip'));
const prefix = 'TifyPlus-Desktop/app/tifyplus/';
const app = strFromU8(archive[prefix + 'index.js']);
const runtime = strFromU8(archive[prefix + 'runtime.js']);
const manifest = JSON.parse(strFromU8(archive[prefix + 'manifest.json']));
assert.deepEqual(manifest.subfiles_extension, ['runtime.js']);
assert.ok(app.includes('__TIFY_BRIDGE_KEY__'));
const catalog = JSON.parse(await readFile('public/theme-catalog/catalog.json', 'utf8'));
const storage = new Map();
const styles = new Map();
const listeners = new Map();
let shortcut;
let route;
const document = {
  getElementById: id => styles.get(id),
  createElement: () => ({ remove() { styles.delete(this.id); } }),
  head: { appendChild: element => styles.set(element.id, element) }
};
const localStorage = { getItem: key => storage.get(key) ?? null, setItem: (key, value) => storage.set(key, value) };
const window = {
  addEventListener: (name, fn) => listeners.set(name, fn),
  dispatchEvent: event => listeners.get(event.type)?.()
};
const React = {
  createElement: (type, props, ...children) => ({ type, props, children }),
  useState: initial => [typeof initial === 'function' ? initial() : initial, () => {}],
  useEffect: fn => fn()
};
const Spicetify = {
  React, Topbar: { Button: function(label, icon, click) { shortcut = click; } },
  Platform: { History: { push: path => { route = path; } } }
};
const context = vm.createContext({ document, window, localStorage, Spicetify, navigator: { language: 'tr' }, Event: class { constructor(type) { this.type = type; } }, setTimeout, fetch: () => Promise.resolve({ ok: false }) });
vm.runInContext(runtime, context);
assert.equal(typeof shortcut, 'function');
shortcut();
assert.equal(route, '/tifyplus');
localStorage.setItem('tifyplus:appearance:v1', 'violet');
window.dispatchEvent({ type: 'tifyplus-appearance' });
assert.match(styles.get('tifyplus-appearance').textContent, /--spice-button:#a78bfa/);
localStorage.setItem('tifyplus:appearance:v1', 'default');
window.dispatchEvent({ type: 'tifyplus-appearance' });
assert.equal(styles.size, 0);
vm.runInContext(app, context);
const root = vm.runInContext('render()', context);
const page = root.type();
const walk = node => node && typeof node === 'object' ? [node, ...(node.children || []).flat(Infinity).flatMap(walk)] : [];
const cards = walk(page).filter(node => node.props?.className === 'tify-card');
assert.equal(cards.length, catalog.themes.length);
assert.ok(cards.every(card => walk(card).some(node => node.type === 'img' && node.props.src.startsWith('data:image/'))));
console.log('PASS: Spotify studio catalog, previews, shortcut and appearance persistence');
