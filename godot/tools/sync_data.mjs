#!/usr/bin/env node
// Electron 版と共通の地図・機体データ（assets/data）を Godot 版（godot/data）へ写す。
// Godot は自分のフォルダ（res://）の外を書き出しに含められないので、使うものだけをここへ複製してコミットする。
// assets/data を作り直したら（fetch-osm、build-far-landcover、Blender のモデルなど）これを実行してください。
//   node godot/tools/sync_data.mjs [--hires]   … --hires：fetch-gsi で作った assets/data-hires の写真と標高も写す（容量大）
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, '..', '..');
const SRC = path.join(ROOT, 'assets', 'data');
const OUT = path.join(ROOT, 'godot', 'data');
const FILES = [
  'terrain.json', 'elevation.json', 'detail.json', 'far_dem.bin',   // 標高（8 km 四方・滑走路周辺・約 300 km 四方）
  'terrain_wide.jpg', 'terrain_detail.jpg',                         // 航空写真
  'landcover.json', 'landcover_mid.png', 'landcover_far.png',       // 土地被覆（遠景の色と上昇気流の発生源）
];
// 地面の近くの質感（Poly Haven、CC0）。粗さは使わない
const PBR = ['grass', 'soil', 'asphalt'].flatMap(k => [`${k}_albedo.jpg`, `${k}_normal.jpg`]).concat('CREDITS.json');
const MODELS = ['duo_discus_t', 'super_dimona', 'glider_trailer', 'windsock', 'pist_tent'];

fs.mkdirSync(path.join(OUT, 'models'), { recursive: true });
let bytes = 0;
const copy = (from, to) => { fs.copyFileSync(from, to); bytes += fs.statSync(to).size; console.log('  ' + path.relative(ROOT, to)); };
for (const f of FILES) copy(path.join(SRC, f), path.join(OUT, f));
fs.mkdirSync(path.join(OUT, 'pbr'), { recursive: true });
for (const f of PBR) copy(path.join(SRC, 'pbr', f), path.join(OUT, 'pbr', f));
for (const m of MODELS) for (const suf of ['', '_lod1']) copy(path.join(SRC, 'models', `${m}${suf}.glb`), path.join(OUT, 'models', `${m}${suf}.glb`));
if (process.argv.includes('--hires')) {
  const H = path.join(ROOT, 'assets', 'data-hires');
  if (!fs.existsSync(H)) throw Error('assets/data-hires がありません（npm run fetch-gsi を先に）');
  fs.mkdirSync(path.join(OUT, 'hires'), { recursive: true });
  for (const f of fs.readdirSync(H)) if (/\.(json|jpg|png|bin)$/.test(f)) copy(path.join(H, f), path.join(OUT, 'hires', f));
}
console.log(`写しました：${(bytes / 1e6).toFixed(1)} MB → ${path.relative(ROOT, OUT)}`);
