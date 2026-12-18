// 大気モデル：平均風（高度による強さと向きの変化）、乱気流、上昇気流（周囲の下降気流と風下への傾き付き）。
// 座標系：x=東, y=上, z=南（北は -z）。
// v5.4：上昇気流は高さで強さと太さが変わる（地表近くは弱く細い、対流の層の中ほどで最大、雲底へ向けて弱まる）。
//       風は高度とともに時計回りに向きを変え（北半球の摩擦層）、300 m より上でもゆっくり強まる。
//       乱気流は、風による地表近くの乱れと、日射による対流の乱れの和（雲底より上は穏やか）。

export const RHO = 1.225;
export const G = 9.81;

// 国際標準大気（ISA）の空気密度 [kg/m³]（高度 h [m]、対流圏）。速度計は密度で補正した指示対気速度（IAS）を示す。
export function airDensity(h) { return RHO * Math.pow(Math.max(0.2, 1 - 2.25577e-5 * h), 4.2559); }

// 練習用に位置を固定した上昇気流（地図とガイドに表示）。旧版と同じ3か所＋追加。
const FIXED_THERMALS = [
  { x: -900, z: -900, r: 260, w: 3.0 },
  { x: 1250, z: 500, r: 300, w: 3.5 },
  { x: 500, z: -2000, r: 230, w: 2.6 },
  { x: -2600, z: 1800, r: 280, w: 2.8 },
  { x: 2900, z: -2700, r: 320, w: 3.2 },
  { x: -1800, z: -3600, r: 250, w: 2.4 }
];

function hash(n) { const s = Math.sin(n * 127.1) * 43758.5453; return s - Math.floor(s); }
// 滑らかな1次元ノイズ（乱気流用）
function noise1(t, seed) {
  const i = Math.floor(t), f = t - i, u = f * f * (3 - 2 * f);
  return (hash(i + seed * 17.3) * (1 - u) + hash(i + 1 + seed * 17.3) * u) * 2 - 1;
}

// 日射による上昇気流の強さ（0〜1）。朝 8:30 ごろから育ち、昼前後が最大、夕方に弱まる。
export function diurnalFactor(hour) { return smooth((hour - 8.5) / 3) * smooth((18 - hour) / 3); }
// 時刻ごとの雲底（対地）[m]。朝は低く（約 700 m）、午後に上がる（約 1500 m）。
export function cloudBaseForHour(hour) { return 700 + 800 * smooth((hour - 9) / 5); }

// 対流の層の中での上昇気流の強さ（zeta＝対地高度／雲底）。地表近くは泡がまとまる前で弱く（0.4）、層の 35% で最大、
// 60% を超えると雲底へ向けて 3 割弱まる。形は観測（Lenschow らの対流境界層の鉛直速度の分布）と滑空の経験則からの推定
export function thermalStrength(zeta) { return (0.4 + 0.6 * smooth(zeta / 0.35)) * (1 - 0.3 * smooth((zeta - 0.6) / 0.3)); }
// 上昇気流の太さ（半径の倍率）。地表近くは細く（0.55）、層の 40% で元の太さになる（推定）
export function thermalWidth(zeta) { return 0.55 + 0.45 * smooth(zeta / 0.4); }

// 寿命のある上昇気流の今の状態。period > 0 の気流は「生まれる→強まる→弱まって消える→少し休む」を繰り返し、
// 生まれ直すたびに発生源のまわりで位置と強さが少し変わる。泡が昇るので、若い気流はまだ低い所にしか届かない。
//   env：強さの倍率（0 なら今は止まっている）、ox/oz：発生源からのずれ [m]、top：届いている高さ（対地）[m]
export function thermalPhase(t, time, cloudBase, out = {}) {
  if (!(t.period > 0)) {
    out.env = 0.85 + 0.15 * Math.sin(time * 0.01 + t.phase);
    out.ox = 0; out.oz = 0; out.top = Infinity; out.age = 0.4;
    return out;
  }
  const u = (time + t.t0) / t.period, k = Math.floor(u), cyc = u - k;
  out.age = cyc;
  out.env = cyc < 0.8 ? Math.pow(Math.sin(Math.PI * cyc / 0.8), 0.7) * (0.7 + 0.6 * hash(k * 3.7 + t.z * 0.01)) : 0;
  out.ox = (hash(k * 7.13 + t.x * 0.01) - 0.5) * t.r * 1.2;
  out.oz = (hash(k * 5.31 + t.z * 0.013) - 0.5) * t.r * 1.2;
  out.top = cloudBase * Math.min(1, cyc / 0.22);
  return out;
}

export class Atmosphere {
  // thermals：上昇気流の一覧（{x, z, r, w, period, t0}、省略時は練習用の固定 6 か所）
  // hour：時刻を与えると日射で強さが変わり、雲底も時刻から決まる（cloudBase を与えればそちらが優先）
  // windVeer：地表から高度 1000 m までに風向が時計回りに変わる角度 [度]（陸上の摩擦層で 20〜30°。既定 20）
  constructor({ windSpeed = 0, windFrom = 0, thermalScale = 1, turbulence = 0.5, cloudBase, hour = null, thermals = null, windVeer = 20 } = {}) {
    this.windSpeed = windSpeed;
    this.windFrom = windFrom * Math.PI / 180; // 風が吹いてくる方位（地表）
    this.veer = windVeer * Math.PI / 180;
    this.thermalScale = thermalScale;
    this.turbulence = turbulence;
    this.hour = hour;
    this.diurnal = hour == null ? 1 : diurnalFactor(hour);
    this.cloudBase = cloudBase ?? (hour == null ? 1350 : cloudBaseForHour(hour));
    // 吹いていく方向の単位ベクトル（地表）
    const to = this.windFrom + Math.PI;
    this.wdx = Math.sin(to); this.wdz = -Math.cos(to);
    const k = thermalScale * this.diurnal;
    this.thermals = k > 0 ? (thermals || FIXED_THERMALS).map(t => ({ period: 0, t0: 0, ...t, w: t.w * k, phase: hash(t.x) * 6.28 })) : [];
    this._ph = {};
  }

  // 上昇気流の今の状態（雲や表示用）
  phase(t, time, out = {}) { return thermalPhase(t, time, this.cloudBase, out); }

  // 高度（対地）での平均風の倍率：対数則、10 m で 1.0、300 m で約 1.6。その上は 1000 m ごとに +0.25（2300 m まで）
  profile(agl) {
    const z0 = 0.05, h = Math.max(1, Math.min(300, agl));
    return Math.log(h / z0) / Math.log(10 / z0) + 0.00025 * Math.max(0, Math.min(2000, agl - 300));
  }

  // 高度（対地）での風が吹いていく方位 [rad]。地表から 1000 m までに veer だけ時計回りに変わる
  windTo(agl) { return this.windFrom + Math.PI + this.veer * smooth(agl / 1000); }

  // 上昇気流中心は風に流されて高度とともに風下へずれる（向きは、そこまで昇る間の平均として半分の高さの風向）
  thermalCenter(t, agl) {
    const drift = this.windSpeed * this.profile(agl) * agl / 2.5, to = this.windTo(agl * 0.5);
    return [t.x + Math.sin(to) * drift, t.z - Math.cos(to) * drift];
  }

  // 上昇気流の鉛直速度 [m/s]
  lift(x, z, agl, time = 0) {
    let w = 0;
    if (!this.thermals.length) return 0;
    const ramp = Math.min(1, Math.max(0, agl) / 160);
    const top = 1 - smooth((agl - this.cloudBase * 0.82) / (this.cloudBase * 0.18));
    if (top <= 0) return 0;
    const zeta = Math.max(0, agl) / this.cloudBase, strength = thermalStrength(zeta), width = thermalWidth(zeta);
    const ph = this._ph;
    for (const t of this.thermals) {
      const [cx, cz] = this.thermalCenter(t, agl);
      thermalPhase(t, time, this.cloudBase, ph);
      if (ph.env <= 0) continue;
      const d = Math.hypot(x - cx - ph.ox, z - cz - ph.oz), r = t.r * width;
      if (d > r * 3.2) continue;
      // 泡の先端より上にはまだ届いていない
      const reach = ph.top === Infinity ? 1 : 1 - smooth((agl - ph.top) / 150);
      if (reach <= 0) continue;
      const core = Math.exp(-(d * d) / (r * r));
      const ring = Math.exp(-((d - 1.7 * r) ** 2) / ((0.55 * r) ** 2));
      w += t.w * strength * ph.env * reach * (core - 0.32 * ring);
    }
    // 熱的な一般沈下（気流のない場所はわずかに下降）
    return (w - 0.12 * this.thermalScale * this.diurnal) * ramp * top;
  }

  // 乱気流の強さ（設定 turbulence に掛ける前の値）：静かな空気の乱れ 0.12 ＋ 風による地表近くの乱れ（高さ 300 m で 1/e）
  // ＋ 日射による対流の乱れ（雲底から 200 m 上で 3 割に）。係数は体感に合わせた推定
  gustiness(agl) {
    const mech = 0.1 * this.windSpeed * Math.exp(-agl / 300);
    const conv = 0.3 * Math.min(1.5, this.thermalScale * this.diurnal) * (1 - 0.7 * smooth((agl - this.cloudBase) / 200));
    return 0.12 + mech + conv;
  }

  // 位置 (x, y, z) と対地高度 agl における風ベクトル（大気の速度）
  wind(x, z, agl, time, out) {
    const m = this.windSpeed * this.profile(agl), to = this.windTo(agl);
    const turb = this.turbulence * this.gustiness(agl) * (agl < 2 ? 0.2 : 1);
    const nx = noise1(time * 0.9 + x * 0.004, 1) * 0.6 + noise1(time * 2.7 + z * 0.01, 2) * 0.4;
    const nz = noise1(time * 0.8 + z * 0.004, 3) * 0.6 + noise1(time * 2.3 + x * 0.01, 4) * 0.4;
    const ny = noise1(time * 1.1 + (x + z) * 0.006, 5) * 0.7 + noise1(time * 3.1, 6) * 0.3;
    const lift = this.lift(x, z, agl, time);
    // 上昇気流の中は乱れが強い
    const tb = turb * (1 + Math.min(1.5, Math.abs(lift) * 0.35));
    out.x = Math.sin(to) * m + nx * tb;
    out.z = -Math.cos(to) * m + nz * tb;
    out.y = lift + ny * tb * 0.8 * Math.min(1, agl / 30);
    out.lift = lift;
    // 突風で左右の翼の揚力がずれて機体が揺すられる（ロール速度 [rad/s] として与える）
    out.roll = noise1(time * 1.7 + x * 0.008, 7) * tb * 0.05 * Math.min(1, agl / 20);
    return out;
  }
}

function smooth(t) { t = Math.max(0, Math.min(1, t)); return t * t * (3 - 2 * t); }
