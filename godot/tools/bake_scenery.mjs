#!/usr/bin/env node
// Electron 版の景観（建物・樹木・送電線・橋・目印など）を、同じ生成コード（src/world）で作って Godot 用に書き出す。
// ブラウザ（Playwright の Chromium）の中で three.js のまま組み立て、glTF と置き場所の bin にする。
//   node godot/tools/bake_scenery.mjs [--quality 2]
// 出力：godot/data/scenery/static.glb（建物など）、protos.glb（樹木などの形）、instances.json / .bin（置き場所と色）
// assets/data（OSM・写真）や src/world を変えたら実行し直してください。
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';
import { createRequire } from 'node:module';
// Playwright（Chromium）が入っている環境で動きます（npm i -g playwright など）
const { chromium } = createRequire(import.meta.url)('playwright');

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '..', '..');
const OUT = path.join(ROOT, 'godot', 'data', 'scenery');
const q = process.argv.includes('--quality') ? Number(process.argv[process.argv.indexOf('--quality') + 1]) : 2;

const tmp = fs.mkdtempSync(path.join(fs.realpathSync(process.env.TMPDIR || '/tmp'), 'bake-'));
await build({ entryPoints: [path.join(HERE, 'bake', 'entry.js')], bundle: true, outfile: path.join(tmp, 'bake.js'), format: 'iife', target: 'chrome120', logLevel: 'warning' });
fs.writeFileSync(path.join(tmp, 'index.html'), '<!doctype html><meta charset="utf-8"><script src="bake.js"></script>');

const DATA = path.join(ROOT, 'assets', 'data');
const server = http.createServer((req, res) => {
  const u = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  const file = u.startsWith('/data/') ? path.join(DATA, u.slice(6)) : path.join(tmp, u === '/' ? 'index.html' : u.slice(1));
  if (!file.startsWith(DATA) && !file.startsWith(tmp)) { res.writeHead(403); return res.end(); }
  fs.readFile(file, (err, buf) => {
    if (err) { res.writeHead(404); return res.end(); }
    const ext = path.extname(file);
    res.writeHead(200, { 'content-type': { '.html': 'text/html', '.js': 'text/javascript', '.json': 'application/json', '.jpg': 'image/jpeg', '.png': 'image/png' }[ext] || 'application/octet-stream' });
    res.end(buf);
  });
}).listen(0);
const port = server.address().port;

const browser = await chromium.launch({ args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader'] });
const page = await browser.newPage();
page.on('console', m => { if (m.type() === 'error' || m.type() === 'warning') console.log('  [page]', m.text().slice(0, 200)); });
await page.goto(`http://127.0.0.1:${port}/?q=${q}`);
await page.waitForFunction(() => window.__bake, null, { timeout: 600000, polling: 1000 });
const r = await page.evaluate(() => window.__bake);
await browser.close(); server.close();
if (r.error) { console.error(r.error); process.exit(1); }

fs.mkdirSync(OUT, { recursive: true });
fs.writeFileSync(path.join(OUT, 'static.glb'), Buffer.from(r.staticGlb, 'base64'));
fs.writeFileSync(path.join(OUT, 'protos.glb'), Buffer.from(r.protoGlb, 'base64'));
fs.writeFileSync(path.join(OUT, 'instances.bin'), Buffer.from(r.instBin, 'base64'));
if (r.mask) fs.writeFileSync(path.join(OUT, 'ground_mask.png'), Buffer.from(r.mask, 'base64'));
if (r.wmask) fs.writeFileSync(path.join(OUT, 'water_mask.png'), Buffer.from(r.wmask, 'base64'));
fs.writeFileSync(path.join(OUT, 'instances.json'), JSON.stringify({ quality: q, ...r.info }, null, 1));
const mb = f => (fs.statSync(path.join(OUT, f)).size / 1e6).toFixed(1) + ' MB';
console.log(`樹木 ${r.info.trees} 本、建物 ${r.info.buildings} 棟、静的メッシュ ${r.info.statics} 個、形 ${r.info.protos.length} 種`);
console.log(`static.glb ${mb('static.glb')} / protos.glb ${mb('protos.glb')} / instances.bin ${mb('instances.bin')}`);
