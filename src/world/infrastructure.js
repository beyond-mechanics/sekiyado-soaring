// 景観の人工物：送電線と鉄塔、橋、関宿 VOR/DME などの塔、遠くの目印（関宿城・東京スカイツリー）。
// 位置は OpenStreetMap（assets/data/osm.json の power / towers / roads[bridge] / structures）から。
// 遠くの目印は OSM の範囲（約 8 km 四方）の外なので、緯度経度を同じ投影で SIM 座標に直して置く。
// 出典：© OpenStreetMap contributors（ODbL 1.0）
import * as THREE from 'three';
import { mergeGeometries } from 'three/examples/jsm/utils/BufferGeometryUtils.js';

// ---------------------------------------------------------------- 座標（fetch-osm.mjs と同じ Web メルカトル換算）
export function latLonToLocal(meta, lat, lon) {
  const C = 40075016.686, Z = 20, T = 256 * 2 ** Z;
  const mx = l => (l + 180) / 360 * T;
  const my = a => (1 - Math.asinh(Math.tan(a * Math.PI / 180)) / Math.PI) / 2 * T;
  const mpp = C * Math.cos(meta.lat * Math.PI / 180) / T;
  return [(mx(lon) - mx(meta.lon)) * mpp, (my(lat) - my(meta.lat)) * mpp];
}

// ---------------------------------------------------------------- 部材（細い角材）をつないで形を作るヘルパー
const _m = new THREE.Matrix4(), _q = new THREE.Quaternion(), _a = new THREE.Vector3(), _b = new THREE.Vector3(), _d = new THREE.Vector3(), _z = new THREE.Vector3(0, 0, 1);
function member(list, a, b, t, color) {
  _a.set(...a); _b.set(...b); _d.subVectors(_b, _a);
  const len = _d.length(); if (len < 1e-3) return;
  const g = new THREE.BoxGeometry(t, t, len);
  _q.setFromUnitVectors(_z, _d.normalize());
  _m.compose(_a.clone().add(_b).multiplyScalar(0.5), _q, new THREE.Vector3(1, 1, 1));
  g.applyMatrix4(_m);
  paint(g, color);
  list.push(g);
}
function paint(g, color) {
  const n = g.attributes.position.count, c = new Float32Array(n * 3);
  for (let i = 0; i < n; i++) { c[i * 3] = color.r; c[i * 3 + 1] = color.g; c[i * 3 + 2] = color.b; }
  g.setAttribute('color', new THREE.BufferAttribute(c, 3));
  return g;
}
const merge = list => {
  // 属性をそろえる（位置・法線・色だけ）。uv の有無が混ざると結合できない
  const norm = list.map(x => {
    const g = x.index ? x.toNonIndexed() : x;
    for (const k of Object.keys(g.attributes)) if (!['position', 'normal', 'color'].includes(k)) g.deleteAttribute(k);
    if (!g.attributes.normal) g.computeVertexNormals();
    return g;
  });
  const g = mergeGeometries(norm); list.forEach(x => x.dispose()); return g;
};

// ---------------------------------------------------------------- 鉄塔（四角鉄塔、2 回線）
// 275 kV：高さ約 62 m、腕金 3 段。60 m を超えるので航空障害の紅白塗装。66 kV：高さ約 32 m、亜鉛めっきの灰色。
const TOWER_TYPES = {
  high: { h: 62, base: 11, top: 3.0, arms: [[42, 8.5], [49, 9.5], [56, 8.5]], peak: 3.5, member: 0.45, striped: true },
  mid: { h: 32, base: 6, top: 1.8, arms: [[22, 4.2], [26, 4.8], [30, 4.2]], peak: 2.2, member: 0.3, striped: false }
};
const GALV = new THREE.Color(0x8d9294), RED = new THREE.Color(0xc4452f), WHITE = new THREE.Color(0xe9e6df);

function towerGeometry(T, detailed) {
  const list = [];
  const half = y => (T.base + (T.top - T.base) * Math.min(1, y / (T.h * 0.62))) / 2;  // 下 6 割で絞り、上は細い胴
  const col = y => !T.striped ? GALV : (Math.floor(y / (T.h / 7)) % 2 ? WHITE : RED);
  const levels = [];
  for (let y = 0; y < T.h - 0.1; y += T.h / 12) levels.push(y);
  levels.push(T.h);
  const corners = y => { const s = half(y); return [[-s, y, -s], [s, y, -s], [s, y, s], [-s, y, s]]; };
  for (let i = 0; i < levels.length - 1; i++) {
    const y0 = levels[i], y1 = levels[i + 1], c0 = corners(y0), c1 = corners(y1), cc = col((y0 + y1) / 2);
    for (let k = 0; k < 4; k++) {
      member(list, c0[k], c1[k], T.member * 1.3, cc);                              // 主柱
      member(list, c1[k], c1[(k + 1) % 4], T.member * 0.7, cc);                     // 水平材
      if (detailed) {                                                                // 斜材（X 字）
        member(list, c0[k], c1[(k + 1) % 4], T.member * 0.5, cc);
        member(list, c1[k], c0[(k + 1) % 4], T.member * 0.5, cc);
      }
    }
  }
  // 腕金（x 方向＝送電線に直角）と架空地線の頂部
  const tips = [];
  for (const [y, len] of T.arms) {
    const s = half(y), cc = col(y);
    for (const side of [-1, 1]) {
      member(list, [side * s, y, -s], [side * (s + len), y, 0], T.member * 0.8, cc);
      member(list, [side * s, y, s], [side * (s + len), y, 0], T.member * 0.8, cc);
      member(list, [side * s, y + 1.6, 0], [side * (s + len), y, 0], T.member * 0.6, cc);
      // がいし連（垂れ下がり 2.5 m）
      member(list, [side * (s + len - 0.3), y, 0], [side * (s + len - 0.3), y - 2.5, 0], T.member * 0.9, new THREE.Color(0x6f7d86));
      tips.push([side * (s + len - 0.3), y - 2.5, 0]);
    }
  }
  const s = half(T.h), cc = col(T.h);
  if (T.peak > 0) {
    for (const side of [-1, 1]) member(list, [side * s, T.h, 0], [side * (s + 1.2), T.h + T.peak, 0], T.member, cc);
    tips.push([-(s + 1.2), T.h + T.peak, 0], [s + 1.2, T.h + T.peak, 0]);
  }
  return { geo: merge(list), tips };
}

function buildPower(group, osm, height, quality) {
  const lines = osm.power || [];
  if (!lines.length) return;
  const mat = new THREE.MeshStandardMaterial({ vertexColors: true, metalness: 0.35, roughness: 0.55 });
  const kinds = {};
  for (const [k, T] of Object.entries(TOWER_TYPES)) kinds[k] = { T, ...towerGeometry(T, quality > 0), mats: [] };
  const wire = [];
  const obj = new THREE.Object3D();
  // 同じ位置の鉄塔（複数の線が共有）は 1 本だけ立てる
  const placed = new Map();
  for (const ln of lines) {
    const kind = (ln.voltage || 0) >= 154000 ? 'high' : 'mid', K = kinds[kind];
    const P = ln.pts;
    const pos = [];
    for (let i = 0; i < P.length; i++) {
      const [x, z] = P[i];
      const a = P[Math.max(0, i - 1)], b = P[Math.min(P.length - 1, i + 1)];
      const dir = Math.atan2(b[0] - a[0], -(b[1] - a[1]));      // 線の向き（北から時計回り）
      const y = height(x, z);
      obj.position.set(x, y - 0.5, z); obj.rotation.set(0, -dir, 0); obj.updateMatrix();
      const key = Math.round(x) + ',' + Math.round(z);
      if (!placed.has(key)) { placed.set(key, true); K.mats.push(obj.matrix.clone()); }
      pos.push(obj.matrix.clone());
    }
    // 電線：隣り合う鉄塔の同じ腕金の先をカテナリー（放物線近似）で結ぶ。弛度はスパンの 3.5 %
    for (let i = 0; i + 1 < pos.length; i++) {
      for (const tip of K.tips) {
        const p0 = new THREE.Vector3(...tip).applyMatrix4(pos[i]), p1 = new THREE.Vector3(...tip).applyMatrix4(pos[i + 1]);
        const span = p0.distanceTo(p1), sag = span * 0.035, n = Math.max(6, Math.min(24, Math.round(span / 25)));
        let prev = p0;
        for (let k = 1; k <= n; k++) {
          const t = k / n, q = p0.clone().lerp(p1, t); q.y -= 4 * sag * t * (1 - t);
          wire.push(prev.x, prev.y, prev.z, q.x, q.y, q.z); prev = q;
        }
      }
    }
  }
  const meshes = [];
  for (const K of Object.values(kinds)) {
    if (!K.mats.length) continue;
    const m = new THREE.InstancedMesh(K.geo, mat, K.mats.length);
    K.mats.forEach((mx, i) => m.setMatrixAt(i, mx));
    m.castShadow = quality > 0; m.receiveShadow = true; m.computeBoundingSphere();
    group.add(m); meshes.push(m);
  }
  const wg = new THREE.BufferGeometry(); wg.setAttribute('position', new THREE.Float32BufferAttribute(wire, 3));
  // 電線は 1 画素の線なので、遠くで重なると黒い帯になる。距離で薄くし（実物も 2 km 先ではほぼ見えない）、空に溶ける色にする
  const wireMat = new THREE.ShaderMaterial({
    transparent: true, depthWrite: false,
    uniforms: { uColor: { value: new THREE.Color(0x3c4247) } },
    vertexShader: 'varying float vDist; void main() { vec4 mv = modelViewMatrix * vec4(position, 1.0); vDist = -mv.z; gl_Position = projectionMatrix * mv; }',
    fragmentShader: 'uniform vec3 uColor; varying float vDist; void main() { float a = 0.8 * (1.0 - smoothstep(250.0, 1800.0, vDist)); if (a < 0.01) discard; gl_FragColor = vec4(uColor, a); }'
  });
  const wl = new THREE.LineSegments(wg, wireMat);
  group.add(wl);
  return { towers: placed.size, wires: wire.length / 6 };
}

// ---------------------------------------------------------------- 橋（道路の bridge=yes 区間を桁・高欄・橋脚で立体に）
const ROAD_W = { motorway: 14, trunk: 11, trunk_link: 7, primary: 10, secondary: 8, tertiary: 7, unclassified: 5, residential: 5, service: 4, track: 3.5, living_street: 4, cycleway: 3, footway: 2.5, path: 2.5, steps: 2 };
const CONCRETE = new THREE.Color(0x9c9b94), DECK = new THREE.Color(0x55575a), RAIL = new THREE.Color(0xc9c8c0), PIER = new THREE.Color(0x8f8d86);

function buildBridges(group, osm, height, water, quality) {
  const list = [];
  let count = 0;
  for (const rd of osm.roads || []) {
    if (!rd.bridge || rd.pts.length < 2) continue;
    // 点を 6 m ごとに細かくして、地面の起伏に沿った桁の高さを求める
    const pts = [];
    for (let i = 0; i + 1 < rd.pts.length; i++) {
      const [x0, z0] = rd.pts[i], [x1, z1] = rd.pts[i + 1], n = Math.max(1, Math.ceil(Math.hypot(x1 - x0, z1 - z0) / 6));
      for (let k = 0; k < n; k++) pts.push([x0 + (x1 - x0) * k / n, z0 + (z1 - z0) * k / n]);
    }
    pts.push(rd.pts[rd.pts.length - 1]);
    const s = [0];
    for (let i = 1; i < pts.length; i++) s.push(s[i - 1] + Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]));
    const L = s[s.length - 1];
    if (L < 8) continue;
    const overWater = water ? pts.some(([x, z]) => water.inWater(x, z)) : L > 60;
    const clear = overWater ? (L > 150 ? 9 : L > 40 ? 5 : 2.5) : 4.5;   // 川の上は大きく、道路・水路を越える橋は小さく
    const g = pts.map(([x, z]) => height(x, z));
    const g0 = g[0], g1 = g[g.length - 1];
    let y = pts.map((p, i) => {
      const t = s[i] / L, ramp = Math.min(1, Math.min(s[i], L - s[i]) / 35);
      return Math.max(g0 + (g1 - g0) * t + 0.4, g[i] + clear * ramp + 0.4);
    });
    for (let it = 0; it < 4; it++) y = y.map((v, i) => i === 0 || i === y.length - 1 ? v : (y[i - 1] + v * 2 + y[i + 1]) / 4);
    const w = (rd.width || (rd.lanes ? rd.lanes * 3.2 + 2 : ROAD_W[rd.kind] || 4)) + 1.5, hw = w / 2, depth = L > 100 ? 2.2 : 1.2;
    // 桁：上面・下面・両側面の帯
    const pos = [], col = [];
    const quad = (a, b, c, d, cl) => { pos.push(...a, ...b, ...c, ...a, ...c, ...d); for (let k = 0; k < 6; k++) col.push(cl.r, cl.g, cl.b); };
    const side = i => { const a = pts[Math.max(0, i - 1)], b = pts[Math.min(pts.length - 1, i + 1)], dx = b[0] - a[0], dz = b[1] - a[1], n = Math.hypot(dx, dz) || 1; return [-dz / n, dx / n]; };
    for (let i = 0; i + 1 < pts.length; i++) {
      const [nx0, nz0] = side(i), [nx1, nz1] = side(i + 1);
      const [x0, z0] = pts[i], [x1, z1] = pts[i + 1], y0 = y[i], y1 = y[i + 1];
      const L0 = [x0 + nx0 * hw, z0 + nz0 * hw], R0 = [x0 - nx0 * hw, z0 - nz0 * hw], L1 = [x1 + nx1 * hw, z1 + nz1 * hw], R1 = [x1 - nx1 * hw, z1 - nz1 * hw];
      quad([L0[0], y0, L0[1]], [L1[0], y1, L1[1]], [R1[0], y1, R1[1]], [R0[0], y0, R0[1]], DECK);                               // 路面
      quad([R0[0], y0 - depth, R0[1]], [R1[0], y1 - depth, R1[1]], [L1[0], y1 - depth, L1[1]], [L0[0], y0 - depth, L0[1]], CONCRETE); // 下面
      quad([L0[0], y0 - depth, L0[1]], [L1[0], y1 - depth, L1[1]], [L1[0], y1 + 1.0, L1[1]], [L0[0], y0 + 1.0, L0[1]], CONCRETE);     // 左の側面＋高欄
      quad([R1[0], y1 - depth, R1[1]], [R0[0], y0 - depth, R0[1]], [R0[0], y0 + 1.0, R0[1]], [R1[0], y1 + 1.0, R1[1]], CONCRETE);     // 右
      const iL0 = [x0 + nx0 * (hw - 0.3), z0 + nz0 * (hw - 0.3)], iL1 = [x1 + nx1 * (hw - 0.3), z1 + nz1 * (hw - 0.3)];
      const iR0 = [x0 - nx0 * (hw - 0.3), z0 - nz0 * (hw - 0.3)], iR1 = [x1 - nx1 * (hw - 0.3), z1 - nz1 * (hw - 0.3)];
      quad([iL1[0], y1, iL1[1]], [iL0[0], y0, iL0[1]], [iL0[0], y0 + 1.0, iL0[1]], [iL1[0], y1 + 1.0, iL1[1]], RAIL);               // 高欄の内側
      quad([iR0[0], y0, iR0[1]], [iR1[0], y1, iR1[1]], [iR1[0], y1 + 1.0, iR1[1]], [iR0[0], y0 + 1.0, iR0[1]], RAIL);
      quad([L0[0], y0 + 1.0, L0[1]], [L1[0], y1 + 1.0, L1[1]], [iL1[0], y1 + 1.0, iL1[1]], [iL0[0], y0 + 1.0, iL0[1]], RAIL);      // 高欄の天端
      quad([iR0[0], y0 + 1.0, iR0[1]], [iR1[0], y1 + 1.0, iR1[1]], [R1[0], y1 + 1.0, R1[1]], [R0[0], y0 + 1.0, R0[1]], RAIL);
    }
    const bg = new THREE.BufferGeometry();
    bg.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3)); bg.setAttribute('color', new THREE.Float32BufferAttribute(col, 3));
    bg.computeVertexNormals(); list.push(bg);
    // 橋脚：桁の下が 3 m 以上空いている所に、約 40 m ごと（短い橋は中央に 1 本）
    const spacing = L > 120 ? 42 : L > 40 ? L / 2 : 0;
    if (spacing) for (let d = spacing; d < L - 10; d += spacing) {
      let i = 0; while (i + 1 < s.length && s[i + 1] < d) i++;
      const [x, z] = pts[i], gap = y[i] - depth - g[i];
      if (gap < 2) continue;
      const [nx, nz] = side(i);
      for (const off of w > 7 ? [-hw * 0.55, hw * 0.55] : [0]) {
        const pg = new THREE.CylinderGeometry(0.8, 0.95, gap + 2, quality > 0 ? 10 : 6);
        pg.translate(x + nx * off, g[i] - 2 + (gap + 2) / 2, z + nz * off);
        list.push(paint(pg, PIER));
      }
      const cap = new THREE.BoxGeometry(w * 0.9, 1.0, 1.8);
      cap.applyMatrix4(new THREE.Matrix4().makeRotationY(-Math.atan2(nz, nx))); cap.translate(x, y[i] - depth - 0.5, z);
      list.push(paint(cap, PIER));
    }
    count++;
  }
  if (!list.length) return 0;
  const mesh = new THREE.Mesh(merge(list), new THREE.MeshStandardMaterial({ vertexColors: true, roughness: 0.85, metalness: 0.05 }));
  mesh.castShadow = quality > 0; mesh.receiveShadow = true;
  group.add(mesh);
  return count;
}

// ---------------------------------------------------------------- 塔：関宿 VOR/DME と、名前のない鉄塔
function buildVor(group, x, z, r, height) {
  const g = new THREE.Group(), y = height(x, z);
  g.position.set(x, y, z);
  const metal = new THREE.MeshStandardMaterial({ color: 0xcfd3d2, metalness: 0.6, roughness: 0.35 });
  const white = new THREE.MeshStandardMaterial({ color: 0xf1f0ea, roughness: 0.6 });
  const R = Math.max(12, Math.min(r * 0.85, 25)), H = 5.5;
  // カウンターポイズ（円盤状の反射板）と支柱
  const disc = new THREE.Mesh(new THREE.CylinderGeometry(R, R, 0.35, 64), metal); disc.position.y = H; g.add(disc);
  const n = 16;
  for (let i = 0; i < n; i++) {
    const a = i / n * Math.PI * 2, p = new THREE.Mesh(new THREE.CylinderGeometry(0.18, 0.22, H, 6), metal);
    p.position.set(Math.cos(a) * R * 0.8, H / 2, Math.sin(a) * R * 0.8); g.add(p);
  }
  const hut = new THREE.Mesh(new THREE.CylinderGeometry(4.5, 4.5, H, 24), white); hut.position.y = H / 2; g.add(hut);
  // 中央のアンテナ小屋と円錐のレドーム、DME アンテナ
  const shelter = new THREE.Mesh(new THREE.CylinderGeometry(2.4, 2.4, 2.6, 24), white); shelter.position.y = H + 1.5; g.add(shelter);
  const cone = new THREE.Mesh(new THREE.ConeGeometry(2.6, 3.2, 24), white); cone.position.y = H + 4.4; g.add(cone);
  const mast = new THREE.Mesh(new THREE.CylinderGeometry(0.12, 0.15, 4, 8), metal); mast.position.y = H + 7.5; g.add(mast);
  g.traverse(o => { if (o.isMesh) { o.castShadow = true; o.receiveShadow = true; } });
  group.add(g);
}

function buildStructures(group, osm, height, quality) {
  let n = 0;
  const generic = [];
  for (const st of osm.structures || []) {
    const [x, z] = st.pt;
    if (/VOR|DME|TACAN/i.test(st.name || '')) { buildVor(group, x, z, st.radius || 20, height); n++; continue; }
    if (st.kind === 'tower' || st.kind === 'mast' || st.kind === 'communications_tower') generic.push({ x, z, h: st.height || 40 });
    else if (st.kind === 'chimney') generic.push({ x, z, h: st.height || 45, chimney: true });
  }
  if (generic.length) {
    const T = { h: 1, base: 0.16, top: 0.05, arms: [], peak: 0, member: 0.012, striped: false };
    const unit = towerGeometry(T, quality > 0).geo;
    const mat = new THREE.MeshStandardMaterial({ vertexColors: true, metalness: 0.35, roughness: 0.55 });
    const chimneys = generic.filter(t => t.chimney), towers = generic.filter(t => !t.chimney);
    const obj = new THREE.Object3D();
    if (towers.length) {
      const m = new THREE.InstancedMesh(unit, mat, towers.length);
      towers.forEach((t, i) => { obj.position.set(t.x, height(t.x, t.z), t.z); obj.scale.setScalar(t.h); obj.rotation.set(0, (t.x * 13 % 6.28), 0); obj.updateMatrix(); m.setMatrixAt(i, obj.matrix); });
      m.castShadow = true; group.add(m);
    }
    for (const c of chimneys) {
      const m = new THREE.Mesh(new THREE.CylinderGeometry(1.4, 2.4, c.h, 16), new THREE.MeshStandardMaterial({ color: 0xd9d6cf, roughness: 0.8 }));
      m.position.set(c.x, height(c.x, c.z) + c.h / 2, c.z); m.castShadow = true; group.add(m);
    }
    n += generic.length;
  }
  return n;
}

// ---------------------------------------------------------------- 遠くの目印
// 関宿城（千葉県立関宿城博物館：利根川と江戸川の分岐点、3 層の天守風の建物。位置は目安）と
// 東京スカイツリー（高さ 634 m、南へ約 34 km。晴れた日は上空からよく見える）
const LANDMARKS = {
  castle: { lat: 36.0716, lon: 139.7962 },
  skytree: { lat: 35.71006, lon: 139.81070 }
};

function buildCastle(group, x, z, height) {
  const g = new THREE.Group(); g.position.set(x, height(x, z), z); g.rotation.y = 0.35;
  const stone = new THREE.MeshStandardMaterial({ color: 0x8c877c, roughness: 0.95 });
  const wall = new THREE.MeshStandardMaterial({ color: 0xf2efe6, roughness: 0.7 });
  const roof = new THREE.MeshStandardMaterial({ color: 0x3d4448, roughness: 0.55, metalness: 0.2 });
  // 石垣（台形）
  const base = new THREE.Mesh(new THREE.CylinderGeometry(15 / Math.SQRT2, 19 / Math.SQRT2, 6, 4, 1), stone);
  base.rotation.y = Math.PI / 4; base.position.y = 3; g.add(base);
  let y = 6;
  const tiers = [[15, 13, 7], [11, 9.5, 6], [7.5, 6.5, 5.5]];
  for (const [w, d, h] of tiers) {
    const body = new THREE.Mesh(new THREE.BoxGeometry(w, h, d), wall); body.position.y = y + h / 2; g.add(body);
    // 反りのある寄棟屋根を、低い四角錐で近似（軒を張り出す）
    const r = new THREE.Mesh(new THREE.CylinderGeometry(0.2, (w + 3) / Math.SQRT2, h * 0.45, 4, 1), roof);
    r.rotation.y = Math.PI / 4; r.scale.z = (d + 3) / (w + 3); r.position.y = y + h + h * 0.2; g.add(r);
    y += h + h * 0.25;
  }
  // 最上層の屋根と鯱（しゃちほこ）代わりの棟
  const top = new THREE.Mesh(new THREE.CylinderGeometry(0.3, 6.5, 4, 4, 1), roof); top.rotation.y = Math.PI / 4; top.position.y = y + 1.6; g.add(top);
  g.traverse(o => { if (o.isMesh) { o.castShadow = true; o.receiveShadow = true; } });
  group.add(g);
}

function buildSkytree(group, x, z, height) {
  const g = new THREE.Group(); g.position.set(x, height(x, z), z);
  const steel = new THREE.MeshStandardMaterial({ color: 0xdfe7ec, roughness: 0.5, metalness: 0.3 });
  const glass = new THREE.MeshStandardMaterial({ color: 0x8e9ca6, roughness: 0.2, metalness: 0.6 });
  // 足元は一辺 68 m の三角形、上へ行くほど円に近づきながら細くなる（ここでは断面を円で近似）
  const pts = [];
  for (const [h, r] of [[0, 39], [60, 30], [150, 22], [250, 17], [340, 14], [450, 11], [495, 8]]) pts.push(new THREE.Vector2(r, h));
  const body = new THREE.Mesh(new THREE.LatheGeometry(pts, 24), steel); g.add(body);
  const deck1 = new THREE.Mesh(new THREE.CylinderGeometry(18, 16, 14, 32), glass); deck1.position.y = 345; g.add(deck1);
  const deck2 = new THREE.Mesh(new THREE.CylinderGeometry(14, 12.5, 9, 32), glass); deck2.position.y = 447; g.add(deck2);
  const ant = new THREE.Mesh(new THREE.CylinderGeometry(2.2, 4.5, 140, 12), steel); ant.position.y = 495 + 70; g.add(ant);
  group.add(g);
}

// ---------------------------------------------------------------- まとめ
export function buildInfrastructure(scene, data, height, quality, water) {
  const group = new THREE.Group(); group.name = 'infrastructure'; scene.add(group);
  const info = { towers: 0, wires: 0, bridges: 0, structures: 0 };
  const osm = data.osm;
  if (osm) {
    Object.assign(info, buildPower(group, osm, height, quality) || {});
    info.bridges = buildBridges(group, osm, height, water, quality);
    info.structures = buildStructures(group, osm, height, quality);
  }
  for (const [k, L] of Object.entries(LANDMARKS)) {
    const [x, z] = latLonToLocal(data.meta, L.lat, L.lon);
    if (k === 'castle') buildCastle(group, x, z, height);
    else buildSkytree(group, x, z, height);
  }
  return { group, info };
}
