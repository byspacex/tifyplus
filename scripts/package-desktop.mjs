import { createHash } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { zipSync } from 'fflate';

const root = fileURLToPath(new URL('../', import.meta.url));
const catalogBytes = await readFile(resolve(root, 'public/theme-catalog/catalog.json'));
const catalog = JSON.parse(catalogBytes);
const files = { 'catalog.json': catalogBytes };
const hash = bytes => createHash('sha256').update(bytes).digest('hex');
const schema = /^[a-z][a-z0-9-]{0,35}$/;

for (const theme of catalog.themes) {
  if (!schema.test(theme.id)) throw new Error('Invalid theme ID: ' + theme.id);
  const expected = new Set(['user.css', 'color.ini', 'LICENSE.txt']);
  for (const variant of theme.variants) {
    const [id, filename, extra] = variant.image.split('/');
    if (id !== theme.id || extra || !/^[a-z0-9_-]+\.(jpg|png)$/.test(filename)) {
      throw new Error('Invalid preview: ' + variant.image);
    }
    expected.add(filename);
  }
  if (expected.size !== Object.keys(theme.files).length) throw new Error('Invalid file count for ' + theme.id);
  for (const name of expected) {
    const path = theme.id + '/' + name;
    const bytes = await readFile(resolve(root, 'public/theme-catalog', path));
    if (theme.files[name] !== hash(bytes)) throw new Error('Catalog hash mismatch: ' + path);
    files[path] = bytes;
  }
  const colors = files[theme.id + '/color.ini'].toString('utf8');
  const schemes = [...colors.matchAll(/^\[([^\]]+)\]/gm)].map(match => match[1]);
  for (const variant of theme.variants) {
    if (!schemes.includes(variant.scheme)) throw new Error('Missing color scheme: ' + theme.id + '/' + variant.scheme);
  }
}

const desktop = {};
const sha = createHash('sha256').update(catalogBytes);
for (const name of ['TifyPlus.exe', 'README.txt', 'LICENSE.txt', 'Studio.xaml', 'Maintenance.ps1', 'Catalog.ps1']) {
  const bytes = await readFile(resolve(root, 'desktop', name));
  const folder = /\.(ps1|xaml)$/.test(name) ? 'TifyPlus-Desktop/app/' : 'TifyPlus-Desktop/';
  desktop[folder + name] = bytes;
  sha.update(bytes);
}
const mark = await readFile(resolve(root, 'public/brand/tify-plus-mark-192.png'));
desktop['TifyPlus-Desktop/app/brand.png'] = mark;
sha.update(mark);
for (const [path, bytes] of Object.entries(files)) desktop['TifyPlus-Desktop/app/theme-catalog/' + path] = bytes;
const appRoot = 'TifyPlus-Desktop/app/tifyplus/';
const appCatalog = catalog.themes.map(theme => ({
  id: theme.id, name: theme.name, author: theme.author, group: theme.group,
  source: theme.source, compatibility: theme.compatibility,
  variants: theme.variants.map(v => ({
    scheme: v.scheme,
    image: 'data:image/' + (v.image.endsWith('.png') ? 'png' : 'jpeg') + ';base64,' + files[v.image].toString('base64')
  }))
}));
const readApp = name => readFile(resolve(root, 'spotify-app', name), 'utf8');
const appIndex = (await readApp('index.template.js'))
  .replace('/*__TIFY_CATALOG__*/ []', JSON.stringify(appCatalog))
  .replace("/*__TIFY_STYLES__*/ ''", JSON.stringify(await readApp('style.css')));
for (const [name, contents] of Object.entries({
  'index.js': appIndex, 'manifest.json': await readApp('manifest.json'), 'runtime.js': await readApp('runtime.js')
})) {
  desktop[appRoot + name] = Buffer.from(contents);
  sha.update(desktop[appRoot + name]);
}
// Include the custom app in the identity used by the scheduled repair package.
desktop['TifyPlus-Desktop/app/release.txt'] = Buffer.from(sha.digest('hex').slice(0, 16) + '\n');

const destination = resolve(process.argv[2] || resolve(root, 'dist/downloads'));
const zip = entries => zipSync(entries, { mtime: new Date(2026, 0, 1), level: 6 });
await mkdir(destination, { recursive: true });
await writeFile(resolve(destination, 'TifyPlus-Desktop.zip'), zip(desktop));
await writeFile(resolve(destination, 'theme-catalog.zip'), zip(files));
console.log('Packaged TifyPlus Desktop and ' + catalog.themes.length + ' catalog themes in ' + destination);
