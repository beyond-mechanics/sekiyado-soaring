// コックピット（室内ビュー）：計器盤（キャンバスに描いた丸型計器とデジタル昇降計）、グレアシールド、
// 操縦桿・エアブレーキレバー・トリム・曳航索の離脱ノブ（モーターグライダーはスロットル）、
// キャノピーの縁、自分の脚と右腕、ヨーストリング。室内ビューのときだけ表示する。
// 座標は機体基準（x = 右, y = 上, -z = 前）。目と計器盤の位置は機体モデルの eye / panel に合わせる。
import * as THREE from 'three';

const LAYOUT = {
  // seat: 自分の座席の中心 x、stick: 操縦桿の付け根、width: 計器盤の幅
  glider: { width: 0.52, hip: [0, -0.12, -2.42], stick: [0, -0.24, -2.8], feet: -3.28, sill: [0.29, 0.22, -3.25, -2.05], brake: [-0.245, 0.06, -2.62], trim: [-0.225, -0.02, -2.42], release: [-0.12, 0.14, -2.96], yaw: [0, 0.63, -2.98] },
  dimona: { width: 0.6, panelX: -0.14, panelDrop: 0.07, housing: 0.98, hip: [-0.3, 0.02, -0.78], stick: [-0.3, -0.1, -1.18], feet: -1.72, sill: [0.6, 0.4, -1.65, -0.4], brake: [0.0, 0.25, -1.05], throttle: [0.0, 0.3, -1.3], release: null, yaw: [-0.3, 0.86, -1.42] }
};

export function makeCockpit(handle, type) {
  const L = LAYOUT[type], E = handle.parts.eye, P = handle.parts.panel.position;
  const root = new THREE.Group(); root.visible = false; handle.group.add(root);
  const mat = (c, r = 0.8, m = 0) => new THREE.MeshStandardMaterial({ color: c, roughness: r, metalness: m });
  const M = {
    dark: mat(0x1c1f22, 0.7), panel: mat(0x2a2e31, 0.85), gel: mat(0xb9bdbd, 0.5), black: mat(0x111214, 0.5),
    blue: mat(0x2f62c9, 0.4), green: mat(0x3a9a4a, 0.4), yellow: mat(0xe8c22a, 0.4), red: mat(0xc83a2c, 0.5), metal: mat(0xa9aeb2, 0.3, 0.8),
    suit: mat(0x2b3a52, 0.9), shoe: mat(0x2a2522, 0.8), skin: mat(0xd9b59a, 0.7)
  };
  const add = (geo, m, x, y, z, parent = root) => { const o = new THREE.Mesh(geo, m); o.position.set(x, y, z); parent.add(o); return o; };

  // ---- 計器盤（キャンバス）
  const W = 1024, H = 440, c = document.createElement('canvas'); c.width = W; c.height = H;
  const g = c.getContext('2d');
  const tex = new THREE.CanvasTexture(c); tex.colorSpace = THREE.SRGBColorSpace; tex.anisotropy = 8;
  const width = L.width, height = width * H / W;
  const face = new THREE.Group(); face.position.copy(P); face.position.x += L.panelX || 0; face.position.y -= L.panelDrop ?? 0.03; face.rotation.x = -0.35; root.add(face);
  const panel = new THREE.Mesh(new THREE.PlaneGeometry(width, height),
    new THREE.MeshStandardMaterial({ map: tex, roughness: 0.55, emissive: 0xffffff, emissiveMap: tex, emissiveIntensity: 0.22, polygonOffset: true, polygonOffsetFactor: -2 }));
  face.add(panel);
  // 計器盤の箱（並列複座は両席にまたがる幅）
  add(new THREE.BoxGeometry((L.housing || width) + 0.03, height + 0.03, 0.1), M.panel, -(L.panelX || 0), 0, -0.052, face);
  // グレアシールド（計器盤の上の庇）：上面は少し丸め、前へ張り出す
  const hood = add(new THREE.CylinderGeometry(0.05, 0.05, (L.housing || width) + 0.04, 20, 1, false, 0, Math.PI), M.dark, -(L.panelX || 0), height / 2 - 0.01, -0.07, face);
  hood.rotation.z = Math.PI / 2; hood.scale.set(0.6, 1, 2.0);
  add(new THREE.BoxGeometry((L.housing || width) + 0.04, 0.01, 0.02), M.black, -(L.panelX || 0), height / 2 + 0.004, 0.025, face);             // 庇の縁ゴム
  // 方位磁石（グレアシールドの上、中央）
  const compass = add(new THREE.CylinderGeometry(0.028, 0.03, 0.04, 16), M.black, 0, height / 2 + 0.045, -0.06, face);
  compass.rotation.x = Math.PI / 2;
  // 曳航索の離脱ノブ（黄）
  if (L.release) add(new THREE.SphereGeometry(0.018, 12, 8), M.yellow, ...L.release);

  // ---- キャノピーの縁（両側の白いゲルコート）と側面のポケット
  const [sx, sy, sz0, sz1] = L.sill;
  for (const side of [-1, 1]) {
    add(new THREE.BoxGeometry(0.03, 0.02, sz1 - sz0), M.gel, side * sx, sy, (sz0 + sz1) / 2);
    add(new THREE.BoxGeometry(0.02, 0.14, (sz1 - sz0) * 0.6), M.dark, side * (sx - 0.03), sy - 0.09, (sz0 + sz1) / 2 + 0.1);
  }

  // ---- 操縦桿：付け根を中心に、ピッチで前後、ロールで左右に倒れる
  const stick = new THREE.Group(); stick.position.set(...L.stick); root.add(stick);
  add(new THREE.CylinderGeometry(0.011, 0.014, 0.42, 10), M.metal, 0, 0.21, 0, stick);
  add(new THREE.CapsuleGeometry(0.02, 0.09, 4, 10), M.black, 0, 0.47, 0, stick);
  add(new THREE.BoxGeometry(0.012, 0.018, 0.01), M.red, 0, 0.5, -0.02, stick);                                     // 送信ボタン
  add(new THREE.CylinderGeometry(0.05, 0.06, 0.02, 14), M.black, 0, 0.01, 0, stick);                                 // 根元のブーツ

  // ---- エアブレーキレバー（青）、トリム（緑）、スロットル（モーターグライダー）
  const lever = (pos, m, len = 0.16) => {
    const pv = new THREE.Group(); pv.position.set(...pos); root.add(pv);
    add(new THREE.CylinderGeometry(0.006, 0.006, len, 6), M.metal, 0, len / 2, 0, pv);
    add(new THREE.SphereGeometry(0.02, 12, 8), m, 0, len, 0, pv);
    return pv;
  };
  const brake = lever(L.brake, M.blue);
  const trim = L.trim ? lever(L.trim, M.green, 0.1) : null;
  const throttle = L.throttle ? lever(L.throttle, M.black, 0.12) : null;

  // ---- 自分の脚（膝を立ててペダルへ）と右腕（操縦桿を握る）
  const [hx, hy, hz] = L.hip;
  const limb = (a, b, r, m) => {
    const len = a.distanceTo(b), o = new THREE.Mesh(new THREE.CapsuleGeometry(r, Math.max(0.01, len - 2 * r), 4, 10), m);
    o.position.copy(a).add(b).multiplyScalar(0.5); o.quaternion.setFromUnitVectors(new THREE.Vector3(0, 1, 0), b.clone().sub(a).normalize());
    root.add(o); return o;
  };
  for (const side of [-1, 1]) {
    const hip = new THREE.Vector3(hx + side * 0.1, hy, hz), knee = new THREE.Vector3(hx + side * 0.13, hy + 0.2, (hz + L.feet) / 2 - 0.02), foot = new THREE.Vector3(hx + side * 0.13, hy - 0.04, L.feet);
    limb(hip, knee, 0.065, M.suit); limb(knee, foot, 0.055, M.suit);
    add(new THREE.BoxGeometry(0.09, 0.1, 0.2), M.shoe, foot.x, foot.y + 0.02, foot.z - 0.05);
  }
  const shoulder = new THREE.Vector3(hx + 0.17, E.y - 0.24, E.z + 0.06);
  const hand = add(new THREE.SphereGeometry(0.035, 12, 8), M.skin, 0, 0, 0);
  const arm = add(new THREE.CylinderGeometry(0.04, 0.036, 1, 10), M.suit, 0, 0, 0);   // 長さ 1 を肩から手まで伸ばす
  const UPV = new THREE.Vector3(0, 1, 0), tmp = new THREE.Vector3();
  const grip = new THREE.Vector3();

  // ---- ヨーストリング：キャノピー前方の外側に貼った赤い毛糸
  const yaw = new THREE.Group(); yaw.position.set(...L.yaw); handle.group.add(yaw); yaw.visible = false;
  const yarn = new THREE.Mesh(new THREE.BoxGeometry(0.004, 0.0012, 0.1), new THREE.MeshBasicMaterial({ color: 0xd8342a })); yarn.position.z = 0.055; yaw.add(yarn);
  add(new THREE.BoxGeometry(0.012, 0.002, 0.012), new THREE.MeshBasicMaterial({ color: 0xbfbfb8 }), 0, -0.001, 0, yaw);   // 貼り付けテープ

  // ---- 計器の描画
  function dial(cx, cy, r, label, ticks, fmt, value, min, max, start = -225, sweep = 270, color = '#f2f2ea') {
    g.save(); g.translate(cx, cy);
    g.fillStyle = '#0b0c0d'; g.beginPath(); g.arc(0, 0, r + 9, 0, 6.29); g.fill();
    // 取り付けねじ
    g.fillStyle = '#55595c'; for (const a of [0.785, 2.356, 3.927, 5.498]) { g.beginPath(); g.arc(Math.cos(a) * (r + 15), Math.sin(a) * (r + 15), 3.5, 0, 6.29); g.fill(); }
    const grd = g.createRadialGradient(-r * 0.3, -r * 0.3, r * 0.1, 0, 0, r); grd.addColorStop(0, '#22272a'); grd.addColorStop(1, '#14171a');
    g.fillStyle = grd; g.beginPath(); g.arc(0, 0, r, 0, 6.29); g.fill();
    g.strokeStyle = '#d9d9d0'; g.fillStyle = '#e8e8de'; g.font = `bold ${Math.round(r * 0.17)}px sans-serif`; g.textAlign = 'center'; g.textBaseline = 'middle';
    for (const t of ticks) {
      const a = (start + (t.v - min) / (max - min) * sweep) * Math.PI / 180;
      g.lineWidth = t.major ? 3 : 1.5; g.beginPath(); g.moveTo(Math.cos(a) * r * (t.major ? 0.8 : 0.87), Math.sin(a) * r * (t.major ? 0.8 : 0.87)); g.lineTo(Math.cos(a) * r * 0.96, Math.sin(a) * r * 0.96); g.stroke();
      if (t.label !== undefined) g.fillText(t.label, Math.cos(a) * r * 0.64, Math.sin(a) * r * 0.64);
    }
    for (const arc of fmt.arcs || []) {
      g.strokeStyle = arc.color; g.lineWidth = 6; g.beginPath();
      g.arc(0, 0, r * 0.93, (start + (arc.from - min) / (max - min) * sweep) * Math.PI / 180, (start + (arc.to - min) / (max - min) * sweep) * Math.PI / 180); g.stroke();
    }
    g.fillStyle = '#9aa0a0'; g.font = `${Math.round(r * 0.11)}px sans-serif`; g.fillText(label, 0, r * 0.36);
    if (fmt.text) { g.fillStyle = '#e8e8de'; g.font = `bold ${Math.round(r * 0.13)}px sans-serif`; g.fillText(fmt.text, 0, r * 0.6); }
    const v = Math.max(min, Math.min(max, value)), a = (start + (v - min) / (max - min) * sweep) * Math.PI / 180;
    g.strokeStyle = color; g.lineWidth = 5; g.lineCap = 'round'; g.beginPath(); g.moveTo(-Math.cos(a) * r * 0.15, -Math.sin(a) * r * 0.15); g.lineTo(Math.cos(a) * r * 0.85, Math.sin(a) * r * 0.85); g.stroke();
    g.fillStyle = '#333'; g.beginPath(); g.arc(0, 0, 8, 0, 6.29); g.fill();
    // ガラスの映り込み
    g.fillStyle = 'rgba(255,255,255,0.05)'; g.beginPath(); g.ellipse(-r * 0.25, -r * 0.35, r * 0.6, r * 0.3, -0.5, 0, 6.29); g.fill();
    g.restore();
  }
  const range = (a, b, step, majorEvery, label) => { const t = []; for (let v = a; v <= b + 1e-6; v += step) { const major = Math.abs(v / majorEvery - Math.round(v / majorEvery)) < 1e-6; t.push({ v, major, label: major && label ? label(v) : undefined }); } return t; };
  const asiT = range(40, 280, 10, 40, v => v), altT = range(0, 1000, 20, 100, v => v / 100), varT = range(-5, 5, 0.5, 1, v => Math.abs(v)), rpmT = range(0, 6000, 250, 1000, v => v / 1000);
  let avg = 0;

  function compassRose(cx, cy, r, heading) {
    g.save(); g.translate(cx, cy); g.fillStyle = '#0d0f11'; g.beginPath(); g.arc(0, 0, r, 0, 6.29); g.fill();
    g.rotate(-heading); g.fillStyle = '#e8e8de'; g.font = `bold ${Math.round(r * 0.24)}px sans-serif`; g.textAlign = 'center'; g.textBaseline = 'middle';
    ['N', 'E', 'S', 'W'].forEach((d, i) => { g.save(); g.rotate(i * Math.PI / 2); g.fillText(d, 0, -r * 0.7); g.restore(); });
    for (let i = 0; i < 36; i++) { g.save(); g.rotate(i * Math.PI / 18); g.fillRect(-1, -r * 0.96, 2, i % 3 ? r * 0.09 : r * 0.15); g.restore(); }
    g.restore(); g.fillStyle = '#f5a623'; g.fillRect(cx - 2, cy - r, 4, r * 0.24);
  }
  // デジタル昇降計（グライダー用の液晶表示を簡略化）：平均上昇率・QFE 高度・滑空場までの距離と方向
  function lcd(x, y, w, h, s, alt) {
    g.fillStyle = '#0b0c0d'; g.fillRect(x - 6, y - 6, w + 12, h + 12);
    g.fillStyle = '#c9d6b8'; g.fillRect(x, y, w, h);
    g.fillStyle = '#1d261a'; g.textAlign = 'left'; g.textBaseline = 'alphabetic';
    g.font = 'bold 15px monospace'; g.fillText('AVG', x + 10, y + 22); g.fillText('QFE', x + 10, y + 52);
    g.font = 'bold 26px monospace'; g.fillText((avg >= 0 ? '+' : '') + avg.toFixed(1), x + 58, y + 26); g.fillText(String(Math.round(alt)).padStart(4, ' '), x + 58, y + 56);
    g.font = '14px monospace'; g.fillText('m/s', x + 135, y + 26); g.fillText('m', x + 135, y + 56);
    const d = Math.hypot(s.x, s.z), brg = Math.atan2(-s.x, s.z), rel = brg - s.heading;
    g.font = 'bold 15px monospace'; g.fillText('FIELD ' + (d / 1000).toFixed(1) + ' km', x + 10, y + h - 12);
    g.save(); g.translate(x + w - 30, y + h / 2); g.rotate(rel); g.beginPath(); g.moveTo(0, -18); g.lineTo(9, 10); g.lineTo(0, 4); g.lineTo(-9, 10); g.closePath(); g.fill(); g.restore();
  }

  function setVisible(v) {
    root.visible = yaw.visible = v;
    // 自分の頭は隠し、胴体は残す（下を見ると胸とハーネスが見える）
    const me = handle.parts.selfPilot;
    if (me) me.children.forEach((o, i) => { if (i > 0) o.visible = !v; });
  }

  return {
    setVisible,
    // 毎フレーム：操縦桿・レバー・腕・ヨーストリング
    animate(s, dt) {
      if (!root.visible) return;
      stick.rotation.set(s.elevator * 0.22, 0, -s.aileron * 0.25);
      grip.set(0, 0.46, 0).applyEuler(stick.rotation).add(stick.position);
      hand.position.copy(grip);
      tmp.subVectors(grip, shoulder); arm.scale.set(1, tmp.length(), 1);
      arm.position.copy(shoulder).addScaledVector(tmp, 0.5); arm.quaternion.setFromUnitVectors(UPV, tmp.normalize());
      brake.rotation.x = (s.brake || 0) * 0.9;
      if (trim) trim.rotation.x = (s.trim - s.a.trim) * 0.04;
      if (throttle) throttle.rotation.x = -(s.engine?.throttle ?? 0) * 0.9 + 0.45;
      // ヨーストリング：横滑りすると尾は風下側へ流れる（機首が右へ滑ると右）。低速ではだらりと垂れる
      yaw.rotation.y = s.beta * 5 + (s.onGround ? 0 : Math.sin(s.time * 13) * 0.04 + Math.sin(s.time * 31) * 0.015);
      // 低速では風に流されず、キャノピーに張り付いたまま少しよれる
      if (s.airspeed < 8) yaw.rotation.y = 0.5 * Math.sin(s.time * 0.7 + 1) * (1 - s.airspeed / 8);
      avg += (s.te - avg) * Math.min(1, dt / 20);
    },
    // 頭の揺れ：荷重で沈み、失速のバフェットと地上滑走で震える（機体座標の位置ずれ [m]）
    headOffset(s, out) {
      const t = s.time, shake = Math.min(1, s.stall * 2) * 0.006 + (s.onGround ? Math.min(1, Math.hypot(s.vx, s.vz) / 20) * 0.004 : 0);
      out.set(Math.sin(t * 37) * shake, -Math.max(-0.03, Math.min(0.05, (s.g - 1) * 0.025)) + Math.sin(t * 53) * shake, 0);
      return out;
    },
    // 0.1 秒ごと：計器の描き直し
    update(s, agl, alt) {
      g.fillStyle = '#25292c'; g.fillRect(0, 0, W, H);
      g.fillStyle = '#2b3034'; g.fillRect(8, 8, W - 16, H - 16);
      const kmh = s.ias * 3.6;   // 速度計は指示対気速度（IAS）
      const r = 104, y = 128;
      dial(128, y, r, 'km/h', asiT, { arcs: [{ from: 65, to: 90, color: '#e6e6e6' }, { from: 90, to: 200, color: '#4caf50' }, { from: 200, to: 280, color: '#e3c54a' }] }, kmh, 40, 280, -225, 315);
      dial(380, y, r, 'TE VARIO m/s', varT, { text: (s.te >= 0 ? '+' : '') + s.te.toFixed(1) }, s.te, -5, 5, 180, 180, '#f5f0c0');
      dial(632, y, r, 'ALT QFE ×100 m', altT, { text: Math.round(alt) + ' m' }, alt % 1000, 0, 1000, -90, 360);
      if (type === 'dimona') dial(884, y, r, 'RPM ×1000', rpmT, { arcs: [{ from: 1400, to: 5500, color: '#4caf50' }, { from: 5500, to: 5800, color: '#e3c54a' }] }, s.engine.rpm, 0, 6000, -225, 270);
      else compassRose(884, y, 92, s.heading);
      // 下の段：デジタル昇降計、無線機、FLARM 表示（飾り）
      lcd(40, 268, 230, 128, s, alt);
      g.fillStyle = '#0b0c0d'; g.fillRect(318, 286, 260, 84); g.fillStyle = '#1a1d1f'; g.fillRect(324, 292, 248, 72);
      g.fillStyle = '#ff9d3a'; g.font = 'bold 26px monospace'; g.textAlign = 'left'; g.fillText('COM', 338, 338);
      g.fillStyle = '#8b8f92'; g.font = '13px sans-serif'; g.fillText('VOL', 500, 320); g.fillText('SQ', 540, 320);
      g.save(); g.translate(720, 330); g.fillStyle = '#0b0c0d'; g.beginPath(); g.arc(0, 0, 52, 0, 6.29); g.fill();
      for (let i = 0; i < 12; i++) { g.fillStyle = '#28402b'; g.beginPath(); g.arc(Math.sin(i / 12 * 6.28) * 38, -Math.cos(i / 12 * 6.28) * 38, 5, 0, 6.29); g.fill(); }
      g.fillStyle = '#9aa0a0'; g.font = '12px sans-serif'; g.textAlign = 'center'; g.fillText('FLARM', 0, 4); g.restore();
      if (type !== 'dimona') { g.fillStyle = '#d9d9d0'; g.font = 'bold 13px sans-serif'; g.textAlign = 'left'; g.fillText(`TRIM ${Math.round(s.trim * 3.6)}`, 820, 300); g.fillText(s.brake ? 'AIRBRAKE OUT' : '', 820, 324); }
      else { g.fillStyle = '#d9d9d0'; g.font = 'bold 14px sans-serif'; g.textAlign = 'left'; g.fillText(`THR ${Math.round(s.engine.throttle * 100)}%`, 820, 300); g.fillText(s.engine.on ? 'ENGINE RUN' : 'ENGINE OFF', 820, 324); }
      tex.needsUpdate = true;
    }
  };
}
