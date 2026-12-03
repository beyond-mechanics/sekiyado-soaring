// Electron 版の景観生成（src/world）をブラウザの中でそのまま動かし、Godot 版が読める形で書き出す。
// godot/tools/bake_scenery.mjs が Chromium（Playwright）で開く。結果は window.__bake に入る。
import * as THREE from 'three';
import { GLTFExporter } from 'three/examples/jsm/exporters/GLTFExporter.js';
import { mergeVertices } from 'three/examples/jsm/utils/BufferGeometryUtils.js';
import { loadTerrainData, makeHeight } from '../../../src/world/terrain.js';
import { buildScenery } from '../../../src/world/scenery.js';
import { buildInfrastructure } from '../../../src/world/infrastructure.js';
import { makeMaterialMask } from '../../../src/world/ground.js';
import { makeWaterMask } from '../../../src/world/water.js';

const QUALITY = Number(new URLSearchParams(location.search).get('q') ?? 2);

async function loadTexture(url) {
  const t = await new THREE.TextureLoader().loadAsync(url);
  t.colorSpace = THREE.SRGBColorSpace;
  return t;
}

function toB64(buf) {
  const u8 = new Uint8Array(buf); let s = '';
  for (let i = 0; i < u8.length; i += 0x8000) s += String.fromCharCode.apply(null, u8.subarray(i, i + 0x8000));
  return btoa(s);
}

async function bake() {
  const data = await loadTerrainData(() => {});
  const height = makeHeight(data);
  const textures = { wide: await loadTexture('data/terrain_wide.jpg') };
  const d = data.detail;
  textures.detailChunks = [{ xmin: d.xmin, zmin: d.zmin, width: d.width, depth: d.depth, texture: await loadTexture('data/terrain_detail.jpg') }];
  const scene = new THREE.Scene();
  const env = { sunDir: new THREE.Vector3(0, 1, 0), sunRadiance: new THREE.Color(1, 1, 1) };
  const scenery = buildScenery(scene, data, textures, height, QUALITY, env);
  const infra = buildInfrastructure(scene, data, height, QUALITY, scenery.water);
  scene.updateMatrixWorld(true);

  // 種類ごとに分ける：
  //   InstancedMesh → 形は 1 つだけ glb に入れ、置き場所（行列）と色は別の bin（Godot の MultiMesh になる）
  //   それ以外のメッシュ → そのまま glb（建物・橋・送電線・目印など）
  const statics = new THREE.Scene(), protos = new THREE.Scene();
  const protoKey = new Map(), inst = [];
  const roles = (o) => {
    for (let p = o; p; p = p.parent) if (p === infra.group) return 'infra';
    return 'scenery';
  };
  const list = [];
  scene.traverse(o => list.push(o));
  for (const o of list) {
    if (o.isInstancedMesh) {
      const key = o.geometry.uuid + '|' + (Array.isArray(o.material) ? o.material.map(m => m.uuid).join() : o.material.uuid);
      if (!protoKey.has(key)) {
        const m = new THREE.Mesh(o.geometry, o.material); m.name = 'proto_' + protoKey.size; protos.add(m);
        protoKey.set(key, { id: protoKey.size, name: m.name, lod: o.userData.lod || '', mats: [], cols: [] });
      }
      const p = protoKey.get(key), e = new THREE.Matrix4(), c = new THREE.Color();
      for (let i = 0; i < o.count; i++) {
        o.getMatrixAt(i, e); e.premultiply(o.matrixWorld);
        const a = e.elements;   // 列優先 4×4 → Godot の Transform3D（基底 3 列＋位置）
        p.mats.push(a[0], a[1], a[2], a[4], a[5], a[6], a[8], a[9], a[10], a[12], a[13], a[14]);
        if (o.instanceColor) o.getColorAt(i, c); else c.setRGB(1, 1, 1);
        p.cols.push(c.r, c.g, c.b);
      }
    } else if ((o.isMesh || o.isLineSegments || o.isLine) && o.visible !== false) {
      if (o.material?.isShaderMaterial) o.material = new THREE.LineBasicMaterial({ color: 0x3a3a38 });
      const m = o.clone(false); m.matrixAutoUpdate = false;
      // 容量を減らす：壁の汚れ用の属性は Godot 側で使わないので外し、同じ頂点はまとめる（索引付きにする）
      if (o.isMesh) {
        let g = o.geometry.clone(); g.deleteAttribute('aWallH');
        g = mergeVertices(g, 1e-4); m.geometry = g;
      } m.matrix.copy(o.matrixWorld); m.name = (roles(o) + '_' + (o.name || statics.children.length));
      statics.add(m);
    }
  }
  const exporter = new GLTFExporter();
  const exp = (s) => exporter.parseAsync(s, { binary: true, onlyVisible: false });
  const protoGlb = await exp(protos), staticGlb = await exp(statics);
  // 置き場所：見出し（JSON）＋ float32 の行列 12 個と色 3 個
  const head = [], chunks = [];
  for (const p of protoKey.values()) {
    head.push({ name: p.name, lod: p.lod, count: p.cols.length / 3 });
    chunks.push(new Float32Array(p.mats), new Float32Array(p.cols));
  }
  const total = chunks.reduce((n, c) => n + c.byteLength, 0), bin = new Uint8Array(total);
  let off = 0; for (const c of chunks) { bin.set(new Uint8Array(c.buffer), off); off += c.byteLength; }
  // 地面の素材マスク（R＝舗装、G＝土、B＝芝。ground.js と同じ。8 km 四方を 4096 画素）
  const m = data.meta, rect = { xmin: m.xmin, zmin: m.zmin, width: m.size, depth: m.size };
  const mask = data.osm ? makeMaterialMask(data.osm, rect, 4096).image.toDataURL('image/png').split(',')[1] : null;
  // 水域マスク（岸を少しぼかしたもの。水面の透明度に使う。water.js と同じ）
  const wmask = data.osm ? makeWaterMask(data.osm, m)?.tex.image.toDataURL('image/png').split(',')[1] : null;
  window.__bake = {
    info: { trees: scenery.treeCount, buildings: scenery.buildingCount, infra: infra.info, statics: statics.children.length, protos: head, mask_rect: [rect.xmin, rect.zmin, rect.width, rect.depth] },
    protoGlb: toB64(protoGlb), staticGlb: toB64(staticGlb), instBin: toB64(bin.buffer), mask, wmask
  };
}
bake().catch(e => { window.__bake = { error: String(e.stack || e) }; });
