// 道路を走る車（godot/scripts/road_traffic.gd）用に、OpenStreetMap の主な道路の線を godot/data/roads.json へ書き出す。
//   node godot/tools/build_roads.mjs
// 入力は assets/data/osm.json（scripts/fetch-osm.mjs）。国道・県道などの幹線（trunk〜tertiary）だけを使う。
// 出典：© OpenStreetMap contributors（ODbL 1.0）
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const osm = JSON.parse(fs.readFileSync(path.join(root, 'assets/data/osm.json'), 'utf8'));
const KINDS = ['trunk', 'trunk_link', 'primary', 'secondary', 'tertiary'];
const r1 = v => Math.round(v * 10) / 10;
const roads = [];
let km = 0;
for (const rd of osm.roads || []) {
  const k = KINDS.indexOf(rd.kind);
  if (k < 0 || !rd.pts || rd.pts.length < 2) continue;
  const p = [];
  for (const [x, z] of rd.pts) p.push(r1(x), r1(z));
  for (let i = 1; i < rd.pts.length; i++) km += Math.hypot(rd.pts[i][0] - rd.pts[i - 1][0], rd.pts[i][1] - rd.pts[i - 1][1]) / 1000;
  const o = { k, p };
  if (rd.lanes) o.l = rd.lanes;
  if (rd.width) o.w = rd.width;
  if (rd.bridge) o.b = 1;
  if (rd.oneway) o.o = 1;
  roads.push(o);
}
const out = { source: osm.source, fetched: osm.fetchedAt, kinds: KINDS, roads };
fs.writeFileSync(path.join(root, 'godot/data/roads.json'), JSON.stringify(out));
console.log(`roads.json：${roads.length} 本、${km.toFixed(1)} km`);
