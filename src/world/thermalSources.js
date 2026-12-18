// 土地被覆（ESA WorldCover）から上昇気流の発生源を選ぶ。
// 日射で温まりやすい所（市街地・裸地・乾いた畑）ほど出やすく、川・湖・湿地・水田の多い低地からは出にくい。
// 選んだ発生源は寿命つきの上昇気流（atmosphere.js の period / t0）として Atmosphere に渡す。
// 座標系：x=東, z=南。分類格子は (x + half) / (2 half) が列、(z + half) / (2 half) が行（北が 0 行目）。

// 分類ごとの「温まりやすさ」（0〜1）
const HEAT = { 10: 0.4, 20: 0.6, 30: 0.7, 40: 0.9, 50: 1.0, 60: 1.0, 70: 0, 80: 0, 90: 0.1, 95: 0.05, 100: 0.5 };

function makeRng(seed) {
  let s = (Math.floor(seed) % 2147483646) + 1;
  return () => (s = (s * 16807) % 2147483647) / 2147483647;
}

// 地点のまわり（約 400 m 四方）の平均の温まりやすさ。水面の割合が多いと強く減らす
export function heatAt(grid, x, z) {
  const { N, half, classes } = grid, px = 2 * half / N;
  let sum = 0, water = 0, n = 0;
  for (let dj = -3; dj <= 3; dj++) for (let di = -3; di <= 3; di++) {
    const i = Math.floor((x + di * 60 + half) / px), j = Math.floor((z + dj * 60 + half) / px);
    if (i < 0 || j < 0 || i >= N || j >= N) continue;
    const c = classes[j * N + i];
    sum += HEAT[c] ?? 0.5; if (c === 80 || c === 90) water++; n++;
  }
  if (!n) return 0;
  return (sum / n) * (1 - 0.6 * water / n);
}

// 上昇気流の一覧を作る。landcover が無いときは null（練習用の固定配置を使う）
//   seed：乱数の種（フライトごとに変えると毎回違う空になる）
//   count：数、radius：滑空場からの範囲 [m]
//   windSpeed [m/s]・windFrom [度]・cloudBase [m]：風が強い日（地表で 4 m/s を超えるあたりから、8 m/s でいっぱい）は、
//     気流が風に沿った列（クラウドストリート）に並ぶ。列の間隔は対流の層の厚さ（雲底）の約 2.7 倍（観測では 2〜4 倍）。
//     列の向きは雲底の半分の高さの風向（地表より約 10° 時計回り）。列の上では発生源どうしの間隔が詰まる
export function generateThermals(landcover, { seed = 1, count = 34, radius = 11000, spacing = 1100, windSpeed = 0, windFrom = 0, cloudBase = 1300 } = {}) {
  const grid = landcover?.grids?.mid;
  if (!grid?.classes) return null;
  const rnd = makeRng(seed * 7919 + 13);
  const street = streetParams(windSpeed, windFrom, cloudBase, rnd());
  // 候補：600 m 間隔の格子を少しずらした点
  const cands = [];
  const step = 600;
  for (let gz = -radius; gz <= radius; gz += step) for (let gx = -radius; gx <= radius; gx += step) {
    let x = gx + (rnd() - 0.5) * step, z = gz + (rnd() - 0.5) * step;
    if (Math.hypot(x, z) > radius) continue;
    // 列からの横のずれ d を求め、列へ引き寄せる。列の近くほど選ばれやすい
    let gain = 1;
    if (street.k > 0) {
      const c = x * street.cx + z * street.cz + street.offset;
      const d = c - Math.round(c / street.gap) * street.gap;
      x -= street.cx * d * 0.7 * street.k; z -= street.cz * d * 0.7 * street.k;
      gain = 1 + street.k * (2.2 * Math.exp(-((d / (0.14 * street.gap)) ** 2)) - 0.6);
    }
    const heat = heatAt(grid, x, z);
    if (heat < 0.25) continue;
    // その日の当たり外れ（雲の影・土の湿り気）を乱数で混ぜる
    // 近い所を少しだけ優先（滑空場から届く範囲に必ずいくつかあるように）
    const near = 1.2 - 0.3 * Math.hypot(x, z) / radius;
    cands.push({ x, z, heat, score: heat * near * gain * (0.45 + 0.9 * rnd()) });
  }
  cands.sort((a, b) => b.score - a.score);
  const out = [];
  for (const c of cands) {
    if (out.length >= count) break;
    const sp = spacing * (1 - 0.3 * street.k);
    if (out.some(t => (t.x - c.x) ** 2 + (t.z - c.z) ** 2 < sp * sp)) continue;
    const r = (170 + 150 * rnd()) * (0.85 + 0.3 * c.heat);
    const w = (1.3 + 2.1 * c.heat) * (0.75 + 0.5 * rnd());
    const period = 900 + 600 * rnd();          // 15〜25 分で生まれ変わる
    out.push({ x: c.x, z: c.z, r, w, period, t0: rnd() * period, heat: c.heat });
  }
  return out;
}

// クラウドストリートの並び方：k＝並びの強さ（0〜1）、(cx, cz)＝列に直角な向きの単位ベクトル、gap＝列の間隔 [m]、offset＝列の位置のずれ
export function streetParams(windSpeed, windFromDeg, cloudBase, r01) {
  const u = Math.max(0, Math.min(1, (windSpeed - 4) / 4)), k = u * u * (3 - 2 * u);
  const to = (windFromDeg + 180 + 10) * Math.PI / 180;   // 吹いていく向き（雲底の半分の高さ）
  const gap = 2.7 * cloudBase;
  return { k, cx: Math.cos(to), cz: Math.sin(to), gap, offset: r01 * gap };
}
