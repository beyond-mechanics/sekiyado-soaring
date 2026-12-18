// 質点＋姿勢の簡易6自由度風モデル。
// 力：揚力（迎角から CL）、抗力（極曲線 CD0 + k·CL² + エアブレーキ）、推力、重力、車輪の転がり抵抗。
// スティック前後 = 迎角の指示（手を離すとトリム迎角＝トリム速度に戻る、実機と同じ速度安定）。
// v5.3：空気密度は高度で変わる（ISA）。横・方向は、ロールの慣性と減衰、補助翼の逆偏揺れ、ラダーと上反角効果、
//       旋回中のオーバーバンク傾向、左右の翼にかかる上昇気流の差によるロールを入れた（ヨーストリングが動く）。
//       ウインチ曳航の索の張力などの外力は env.ext {x, y, z} [N] で受け取る。
import { RHO, G, airDensity } from './atmosphere.js';

// 機体の値は公表値に合わせた（scripts は ue5/tests の C++ と共通）。
//   Duo Discus T：翼幅 20 m、翼面積 16.4 m²、複座で約 620 kg、最良滑空比 45（約 100 km/h）、最小沈下 約 0.58 m/s、VNE 250 km/h
//   Super Dimona HK36 TC（100 hp）：翼幅 16.33 m、翼面積 15.3 m²、最大 770 kg、滑空比 27（フェザー時）、最小沈下 約 1.0 m/s
// 抗力係数は CD0 + k·CL²（誘導抗力、k ≈ 1/(π e AR)）に、層流翼の「バケット」の外で増える形状抗力を足す：
//   CL > CLhi では kHi·(CL − CLhi)²（低速で沈下が増える）、CL < CLlo では kLo·(CLlo − CL)²（高速側）
// rollRate：最大ロール速度 [rad/s]、rollTau：ロールの応答の時定数 [s]（翼が長いほど重い）
// v5.4 で足した値（どれも資料が無いので推定）：
//   spinRate：自転（スピン）の旋転の速さの目安 [rad/s]。0 なら自転しない（T 尾翼のビジネスジェットは失速警報・スティックプッシャーで守られる）
//   brakeLift：エアブレーキ全開で失う揚力の割合（翼上面のスポイラー型。失速速度が数 % 上がる）
//   monoWheel：主輪が 1 個（グライダー）。地上では補助翼で翼を水平に保つ。tipAngle：翼端が地面に着く傾き [rad]
//   loopGain：接地・滑走で横滑りしたときの偏揺れ [rad/s per m/s]。正＝主輪が重心より前（尾輪式・グライダー。負＝前輪式で、Dimona TC・震電・ホンダジェット）で、機首が進む向きから離れていく
//             （グラウンドループ）。負＝前輪式で、進む向きへ戻る
//   ballastMax：水バラストの最大量 [kg]（Duo Discus T の最大全備 700 kg − 複座 620 kg）
export const AIRCRAFT = {
  glider: {
    name: 'Duo Discus T（複座）', mass: 620, S: 16.4, span: 20, CLa: 5.6, alpha0: -0.045, CLmax: 1.5,
    CD0: 0.00874, k: 0.01414, CLhi: 1.0, kHi: 0.04, CLlo: 0.4, kLo: 0.025, CDbrake: 0.08, trim: 25, vne: 69.4, gearH: 0.95, groundAlpha: 0.06,
    mu: 0.07, brakeMu: 0.35, rollRate: 0.45, rollTau: 0.5, power: 0, staticThrust: 0,
    spinRate: 1.25, brakeLift: 0.1, monoWheel: true, tipAngle: 0.1, loopGain: 0.035, ballastMax: 80
  },
  dimona: {
    name: 'SUPER DIMONA TC100', mass: 770, S: 15.3, span: 16.3, CLa: 5.3, alpha0: -0.04, CLmax: 1.75,
    CD0: 0.016, k: 0.0215, CLhi: 1.1, kHi: 0.03, CLlo: 0.35, kLo: 0.02, CDbrake: 0.07, trim: 28, vne: 72, gearH: 1.25, groundAlpha: 0.02,
    mu: 0.06, brakeMu: 0.35, rollRate: 0.6, rollTau: 0.4, power: 73500, propEff: 0.58, staticThrust: 2100,
    spinRate: 1.35, brakeLift: 0.1, loopGain: -0.05
  },
  // Extra 330LX（タンデム複座の曲技機、Lycoming AEIO-580 315 hp）：翼幅 7.5 m、翼面積 10.7 m²、2 名で約 870 kg、対称翼。
  //   失速 約 115 km/h、水平最大 約 340 km/h、VNE 407 km/h、ロール 200°/s 程度（実機は 400°/s 超、キーボードで扱える速さに）。
  //   エアブレーキは無い（CDbrake 0、B／A は地上の車輪ブレーキだけ）
  extra: {
    name: 'Extra 330LX（曲技機）', mass: 870, S: 10.7, span: 7.5, CLa: 4.6, alpha0: 0, CLmax: 1.25,
    CD0: 0.031, k: 0.081, CLhi: 0.9, kHi: 0.02, CLlo: -1, kLo: 0, CDbrake: 0, trim: 50, vne: 113, gearH: 1.12, groundAlpha: 0.10,
    mu: 0.05, brakeMu: 0.4, rollRate: 3.5, rollTau: 0.12, power: 235000, propEff: 0.8, staticThrust: 6500, aerobatic: true,
    spinRate: 2.2, loopGain: 0.035
  },
  // 九州飛行機 J7W1 震電（1945 年の試作局地戦闘機。エンテ型・推進式）：全幅 11.114 m、全長 9.66 m、主翼面積 20.5 m²、
  //   正規全備 4,928 kg、ハ43-42（離昇 2,130 hp、二段過給で 8,400 m で 1,660 hp）、6 翅 直径 3.4 m の推進式プロペラ。
  //   計画値：最大 750 km/h（高度 8,700 m）、8,000 m まで 10 分 40 秒。試作 1 号機は 1945-08-03 に初飛行、計 3 回・約 45 分だけ飛んだ。
  //   CD0・k・CLmax・フラップ・VNE は資料が無いので同時代の戦闘機からの推定。B／A は着陸フラップ（揚力 +0.6）。
  //   critAlt：過給機の全開高度（ここまでは出力が落ちない）。torqueYaw：離陸滑走で右へ取られる（試験飛行の記録）
  shinden: {
    name: '震電 J7W1（試作戦闘機）', mass: 4928, S: 20.5, span: 11.114, CLa: 4.8, alpha0: -0.02, CLmax: 1.35,
    CD0: 0.020, k: 0.066, CLhi: 1.0, kHi: 0.02, CLlo: -1, kLo: 0, CDbrake: 0.03, flapCL: 0.6, CDgear: 0.012, trim: 85, vne: 200, gearH: 2.0, groundAlpha: 0.03,
    mu: 0.04, brakeMu: 0.35, rollRate: 1.4, rollTau: 0.25, power: 1300000, propEff: 0.82, staticThrust: 17000, critAlt: 8400, torqueYaw: 0.05, aerobatic: true,
    spinRate: 1.6, loopGain: -0.06
  },
  // HondaJet HA-420（ホンダの小型ビジネスジェット）：全幅 12.12 m、全長 12.99 m、主翼面積 約 17.3 m²（縦横比 8.5）、
  //   最大離陸重量 4,853〜5,034 kg（ここでは 2 名・燃料 6 割の 4,400 kg）、GE Honda HF120 ×2（各 2,050 lbf ≒ 9.1 kN）。
  //   最大巡航 422 kt（約 780 km/h）、運用限界 270 KIAS・M0.72、最大運用高度 43,000 ft。主翼の上にエンジン（OTWEM）。
  //   jet：推力は速度でほぼ変わらず高度とともに減る（ターボファン）。B／A は二重隙間フラップ（着陸 50°で揚力 +0.85）
  hondajet: {
    name: 'HondaJet HA-420（ビジネスジェット）', mass: 4400, S: 17.3, span: 12.12, CLa: 5.2, alpha0: -0.03, CLmax: 1.5,
    CD0: 0.024, k: 0.047, CLhi: 1.1, kHi: 0.02, CLlo: -1, kLo: 0, CDbrake: 0.05, flapCL: 0.85, CDgear: 0.015, trim: 85, vne: 139, gearH: 1.25, groundAlpha: 0.02,
    mu: 0.025, brakeMu: 0.4, rollRate: 0.8, rollTau: 0.45, power: 1, staticThrust: 18200, jet: true,
    spinRate: 0, loopGain: -0.08
  }
};

function wrapPi(x) { return x - 2 * Math.PI * Math.floor((x + Math.PI) / (2 * Math.PI)); }
function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, v)); }
function smooth(t) { t = clamp(t, 0, 1); return t * t * (3 - 2 * t); }
// いまの全備重量 [kg]（水バラスト込み）
export function totalMass(s) { return s.a.mass + s.ballast; }

// 形状抗力係数（揚力係数で変わる）
export function profileCD(a, CL) {
  const hi = Math.max(0, CL - a.CLhi), lo = Math.max(0, a.CLlo - CL);
  return a.CD0 + a.kHi * hi * hi + a.kLo * lo * lo;
}

export const RUNWAY_HEADING = -0.131;   // RWY 36 の方位（北から時計回り, rad）
// 離陸・着陸の向き：普段は RWY 18（北端から南へ）を使う（2026-11 部員の指摘で反転）
export const TAKEOFF_HEADING = RUNWAY_HEADING + Math.PI;
export const RUNWAY_LENGTH = 1500, RUNWAY_WIDTH = 90;

export function runwayCoords(x, z) {
  const s = Math.sin(RUNWAY_HEADING), c = Math.cos(RUNWAY_HEADING);
  return { along: x * s - z * c, cross: x * c + z * s };
}
export function inRunway(x, z) {
  const { along, cross } = runwayCoords(x, z);
  return Math.abs(along) < RUNWAY_LENGTH / 2 && Math.abs(cross) < RUNWAY_WIDTH / 2;
}

const wind = { x: 0, y: 0, z: 0, lift: 0, roll: 0 };
const NO_FORCE = { x: 0, y: 0, z: 0 };

export function createState(type, opts) {
  const a = AIRCRAFT[type];
  return {
    type, a,
    x: opts.x, y: opts.y, z: opts.z,
    vx: 0, vy: 0, vz: 0,
    heading: opts.heading, bank: 0, pitch: 0, alpha: 0, beta: 0, p: 0, spin: 0, ballast: 0, bounces: 0,
    airspeed: 0, ias: 0, onGround: !!opts.onGround, hasFlown: !opts.onGround,
    trim: a.trim, brake: 0, stall: 0, te: 0, teRaw: 0, lift: 0, g: 1,
    engine: { on: false, throttle: opts.onGround ? 1 : 0.65, rpm: 0 },
    gearUp: false, wheelBrake: 0,
    time: 0, touchdown: null, prevV: 0, distance: 0, maxAgl: 0,
    aileron: 0, elevator: 0, rudder: 0, wheelSpin: 0
  };
}

// 対気速度ベクトル v を与えて、初期化（空中スタート）
export function launch(s, speed) {
  s.vx = Math.sin(s.heading) * speed; s.vz = -Math.cos(s.heading) * speed; s.vy = 0;
  s.airspeed = speed; s.ias = speed * Math.sqrt(airDensity(s.y) / RHO); s.prevV = speed;
  s.alpha = trimAlpha(s.a, s.trim, totalMass(s));
}

export function trimAlpha(a, v, mass = a.mass) {
  const CL = 2 * mass * G / (RHO * a.S * v * v);
  return CL / a.CLa + a.alpha0;
}

// flap：フラップの下げ具合 0〜1（flapCL のある機体だけ。揚力曲線が flapCL だけ上へずれる）
// spoil：エアブレーキで失う揚力の割合（0〜brakeLift）。失速する迎角は同じで、揚力係数が全体に下がる
function CLof(a, alpha, flap = 0, spoil = 0) {
  const dCL = (a.flapCL || 0) * flap, CLmax = a.CLmax + dCL, alpha0 = a.alpha0 - dCL / a.CLa;
  const stallA = CLmax / a.CLa + alpha0, keep = 1 - spoil;
  if (alpha <= stallA) return { CL: a.CLa * (alpha - alpha0) * keep, stall: 0 };
  const over = alpha - stallA;
  return { CL: Math.max(0.75, CLmax - over * 4.0) * keep, stall: Math.min(1, over / 0.06) };
}

/**
 * 1 ステップ進める。
 * input: { roll, pitch, yaw }  (-1..1)   assist: bool
 * env:   { atmo, height(x,z) }
 */
export function stepFlight(s, input, dt, env, assist) {
  const a = s.a, atmo = env.atmo, E = env.ext || NO_FORCE;
  const mass = a.mass + s.ballast, W = mass * G;
  const rho = airDensity(s.y), sigma = Math.sqrt(rho / RHO);
  const ground = env.height(s.x, s.z);
  const agl = s.y - ground - a.gearH;
  atmo.wind(s.x, s.z, Math.max(0, agl), s.time, wind);
  s.lift = wind.lift;

  // エンジン回転数（一次遅れ）と推力
  let T = 0;
  if (a.power) {
    const e = s.engine, target = e.on ? 1800 + 3700 * e.throttle : 0;
    e.rpm += (target - e.rpm) * Math.min(1, dt * (e.on ? (a.jet ? 0.6 : 1.6) : 0.7));   // ジェットは回転の上がりが遅い
    const p = Math.max(0, (e.rpm - 1400) / 4100);
    const Vf = Math.max(s.airspeed, 1);
    if (!e.on) T = 0;
    else if (a.jet) T = a.staticThrust * p * (rho / RHO) ** 0.9 * Math.max(0.3, 1 - 0.0015 * s.airspeed);   // ターボファン：高度で減り、速度で少し減る
    else {
      // 自然吸気なら出力は空気密度に比例。過給機付き（critAlt）は全開高度までは落ちない
      const dens = a.critAlt ? Math.min(1, rho / airDensity(a.critAlt)) : rho / RHO;
      T = Math.min(a.staticThrust * p, a.power * p ** 1.5 * a.propEff / Vf) * dens;
    }
  }
  const flap = a.flapCL ? s.brake : 0;
  const spoil = a.brakeLift ? s.brake * a.brakeLift : 0;

  // 対気速度
  let ax = s.vx - wind.x, ay = s.vy - wind.y, az = s.vz - wind.z;
  let V = Math.hypot(ax, ay, az);

  // 操縦舵面（描画用）
  s.aileron += (input.roll - s.aileron) * Math.min(1, dt * 8);
  s.elevator += (input.pitch - s.elevator) * Math.min(1, dt * 8);
  s.rudder += (input.yaw - s.rudder) * Math.min(1, dt * 8);

  const brakeCD = s.brake * a.CDbrake;

  if (s.onGround) {
    // ---- 地上滑走 ----
    // 速度を機軸の前後（gs）と左右（slide、右へ正）に分ける。偏流を残して接地すると slide が残り、車輪の横の摩擦で止まるまで横へ滑る
    const hx = Math.sin(s.heading), hz = -Math.cos(s.heading), rx = -hz, rz = hx;
    let gs = s.vx * hx + s.vz * hz;
    let slide = s.vx * rx + s.vz * rz;
    const wr = wind.x * rx + wind.z * rz;                     // 横風（右へ吹く成分。正なら左からの風）
    const Va = Math.max(0, gs - (wind.x * hx + wind.z * hz)); // 機軸方向の対気速度
    // 昇降舵：一定速度以上で機首上げ可能
    const authority = Math.min(1, Math.max(0, (Va * sigma - 12) / 10));
    s.beta += (0 - s.beta) * Math.min(1, dt * 4);
    s.spin += (0 - s.spin) * Math.min(1, dt * 4);
    const alphaCmd = a.groundAlpha + Math.max(0, input.pitch) * 0.17 * authority;
    s.alpha += (alphaCmd - s.alpha) * Math.min(1, dt * 3);
    const { CL } = CLof(a, s.alpha, flap, spoil);
    const q = 0.5 * rho * Va * Va;
    const L = q * a.S * CL, D = q * a.S * (profileCD(a, CL) + a.k * CL * CL + brakeCD);
    const N = Math.max(0, W - L - E.y), load = N / W;
    // 車輪ブレーキ：フラップのある機体は別のブレーキ（wheelBrake）、ほかはエアブレーキと同じ操作
    const mu = a.mu + (a.flapCL ? s.wheelBrake : s.brake) * a.brakeMu;
    // 車輪の横の摩擦（係数 0.6、推定）で横滑りが止まる。滑っている間は前へ進む勢いも削られる
    const dSlide = 0.6 * G * load * dt, slide0 = Math.abs(slide);
    slide = slide0 <= dSlide ? 0 : slide - Math.sign(slide) * dSlide;
    const scrub = slide0 > dSlide ? 0.3 * G * load * Math.min(1, slide0 / Math.max(gs, 2)) : 0;
    // 主輪 1 個の機体：翼端が地面を擦っていると抵抗になり、擦った側へ機首が取られる
    const tip = a.monoWheel ? a.tipAngle : 0;
    const drag = tip > 0 && Math.abs(s.bank) >= tip - 1e-6 && gs > 2 ? Math.sign(s.bank) : 0;
    const fr = gs > 0.05 ? mu * N + (scrub + Math.abs(drag) * 1.2) * mass : 0;
    const acc = (T + E.x * hx + E.z * hz - D - fr) / mass;
    gs = Math.max(0, gs + acc * dt);
    // 方向：ラダー（アシスト時は左右キーでも曲がる）、横風での風見（風上へ向く）、横滑りによる偏揺れ、翼端の引きずり
    const roll = Math.min(1, gs / 4 + 0.15);
    let yawRate = (assist ? input.roll * 0.9 + input.yaw : input.yaw) * 0.32 * roll;
    yawRate += 0.012 * (slide - wr) * Math.min(1, gs / 5) * (assist ? 0.3 : 1);   // 垂直尾翼は横からの風（対気）に対して風見になる
    yawRate -= (a.loopGain || 0) * slide * Math.min(1, gs / 10);
    yawRate += drag * 0.2 * Math.min(1, gs / 8);
    if (a.torqueYaw) yawRate += a.torqueYaw * T / a.staticThrust;   // 強いプロペラの反トルクで機首が取られる
    // 速度ベクトルは向きを変える前の機軸で組み直す（機首が振れた分は次のステップで横滑りになる）
    s.vx = hx * gs + rx * slide; s.vz = hz * gs + rz * slide; s.vy = 0;
    s.heading += yawRate * dt;
    // 翼の傾き
    if (tip > 0 && !(!s.hasFlown && Va * sigma < 10)) {
      // 補助翼の効きは動圧に比例（約 50 km/h でいっぱい）。遅くなると翼を支えきれず、傾いている側（水平なら風下側）へ倒れて翼端が着く
      const qf = Math.min(1, (Va * sigma / 14) ** 2);
      const lean = s.bank > 1e-4 ? 1 : s.bank < -1e-4 ? -1 : (wr >= 0 ? 1 : -1);
      const ail = assist ? clamp(-s.bank * 12 - wr * 0.04, -1, 1) : input.roll;
      s.p = ail * 0.5 * qf + 0.006 * wr * Math.min(1, (Math.abs(wr) + Va) / 10) + 0.15 * lean * (1 - qf);
      s.bank = clamp(s.bank + s.p * dt, -tip, tip);
    } else {
      // 車輪が 2 つ以上の機体、または発航前（翼端を人が持っている）
      s.p = 0;
      s.bank += (0 - s.bank) * Math.min(1, dt * 4);
    }
    s.x += s.vx * dt; s.z += s.vz * dt;
    s.y = env.height(s.x, s.z) + a.gearH;
    s.pitch = s.alpha - a.groundAlpha * 0.5;
    s.airspeed = Va; s.ias = Va * sigma; s.stall = 0; s.g = 1;
    s.wheelSpin += gs * dt / 0.3;
    // 着陸滑走の記録：まだ速いうち（約 30 km/h 以上）に機首が振れた最大の角度（グラウンドループの判定）と翼端の接地
    const td = s.touchdown;
    if (td && gs > 8) {
      td.swing = Math.max(td.swing, Math.abs(wrapPi(s.heading - td.heading)));
      if (drag) td.wingDrag = true;
    }
    // 離陸：揚力が重量を上回ったら浮揚
    if (L + E.y > W * 1.02 && Va * sigma > 15) { s.onGround = false; s.vy = 0.3; s.y += 0.05; s.hasFlown = true; s.touchdown = null; s.bounces = 0; }
  } else {
    // ---- 空中 ----
    if (V < 3) { V = 3; }
    const vx = ax / V, vy = ay / V, vz = az / V;
    // 迎角：トリム迎角 ± スティック（一次遅れ）。自転中は機首が上がろうとする（慣性で迎角が大きいまま保たれる）ので、
    // 操縦桿を中立に戻しただけでは失速から抜けにくい
    const aTrim = trimAlpha(a, s.trim, mass);
    const alphaCmd = aTrim + (input.pitch >= 0 ? input.pitch * 0.17 : input.pitch * 0.2) + 0.06 * Math.abs(s.spin);
    // 速度（動圧）が低いと舵の効きが落ちる
    const ias = V * sigma, eff = Math.min(1, ias / 18);
    s.alpha += (alphaCmd - s.alpha) * Math.min(1, dt * 3.2 * eff);
    const { CL, stall } = CLof(a, s.alpha, flap, spoil);
    s.stall = stall;
    const q = 0.5 * rho * V * V;
    const L = q * a.S * CL;
    // 横・方向
    const effV = Math.min(1, ias / 20);
    // 横滑り角 beta（機首が飛行方向より右で正）：ラダー、補助翼の逆偏揺れ（揚力係数が大きい低速ほど強い）、風見安定で戻る。
    // アシスト時はラダーを自動で合わせる（逆偏揺れなし）。
    let betaCmd = input.yaw * 0.12 * effV;
    if (!assist) betaCmd -= 0.09 * s.aileron * Math.min(1.2, CL);
    s.beta += (betaCmd - s.beta) * Math.min(1, dt * 2.5 * Math.max(0.3, effV));
    // 自転（スピン）：深い失速で左右の翼の揚力が釣り合わなくなると、落ちた側の翼がさらに失速して回り続ける。
    //   きっかけ：ラダー、横滑り、当て舵（失速中に補助翼で翼を起こそうとすると、下げた補助翼の側の迎角が増えて逆に落ちる）、
    //   旋回の内側の翼（遅くて迎角が大きい）。わずかな左右差（bias）で、まっすぐの失速でも片翼がゆっくり落ちる。
    //   旋転が毎秒 0.3 rad を超えて回り始めると舵を中立にしても続き（keep）、反対のラダーで止まる。失速から抜ければ（操縦桿を前へ）すぐ止まる。
    //   アシスト時は入りにくく、舵を戻せば止まる。spin は旋転の速さ [rad/s]（右回りが正）
    const deep = a.spinRate ? smooth((stall - 0.25) / 0.5) : 0;
    let asym = input.yaw * 0.9 + s.beta * 5 - s.aileron * 0.5 + 0.3 * Math.sin(s.bank) + 0.12 * Math.sin(s.time * 0.7 + 1.3);
    if (assist) asym *= 0.35;
    const keep = assist ? 0 : 0.7 * Math.sign(s.spin) * smooth((Math.abs(s.spin) - 0.3) / 0.4);
    const spinCmd = deep * clamp(asym + keep, -1, 1) * (a.spinRate || 0);
    s.spin += (spinCmd - s.spin) * Math.min(1, dt / (deep > 0 ? 0.8 : 0.45));
    const sn = a.spinRate ? s.spin / a.spinRate : 0, sa = Math.abs(sn);
    // 地面効果：翼幅程度の高さ以下で誘導抗力が減る（McCormick の近似）
    const hb = Math.max(0.05, (agl + a.gearH) / a.span), ge = (16 * hb * hb) / (1 + 16 * hb * hb);
    // 自転中は大きな迎角で落ちるので抗力が非常に大きい（CD ≒ 1。1 旋転で数十 m 失う）
    const CD = profileCD(a, CL) + a.k * ge * CL * CL + brakeCD + (a.CDgear && !s.gearUp ? a.CDgear : 0)
      + stall * 0.09 + Math.abs(s.beta) * 0.03 + s.beta * s.beta * 0.5 + sa * sa * 0.9;
    const D = q * a.S * CD;
    // 左右の翼にかかる上昇気流の差（翼幅の両端で比べる）：強い側の翼が持ち上がる
    const hs = a.span * 0.5, rgx = Math.cos(s.heading), rgz = Math.sin(s.heading);
    const wl = atmo.lift(s.x - rgx * hs, s.z - rgz * hs, Math.max(0, agl), s.time), wr = atmo.lift(s.x + rgx * hs, s.z + rgz * hs, Math.max(0, agl), s.time);
    const disturb = (wl - wr) / a.span + wind.roll;
    // 自転中は回る側へ約 65° まで傾く
    const spinRoll = 1.6 * (sn * 1.15 - s.bank) * sa;
    if (assist && !a.aerobatic) {
      const target = input.roll * 0.95, b0 = s.bank;
      s.bank += (target - s.bank) * Math.min(1, dt * 1.6 * effV) + (disturb * 0.3 + spinRoll) * dt;
      s.p = (s.bank - b0) / dt;
    } else {
      // ロール速度 p：補助翼の指示へ時定数 rollTau で近づく（慣性と減衰）。上反角効果（横滑りで傾く）、
      // 長い翼の旋回で外側の翼が速く揚力が大きいことによるオーバーバンク傾向、突風・上昇気流の差を足す。
      const pCmd = input.roll * a.rollRate * effV * (1 - stall * 0.5)
        + 0.8 * s.beta * effV + 0.02 * Math.sin(2 * s.bank) * a.span / Math.max(V, 10) + disturb + spinRoll;
      s.p += (pCmd - s.p) * Math.min(1, dt / a.rollTau);
      s.bank += s.p * dt;
    }
    // 曲技機は横転できる（傾きは ±π で一周）。ほかは ±77° で止める
    if (a.aerobatic) s.bank = wrapPi(s.bank);
    else s.bank = Math.max(-1.35, Math.min(1.35, s.bank));
    const hv0 = Math.atan2(ax, -az);

    // 右方向ベクトル r = v × up、揚力方向 = (r × v)·cos(bank) + r·sin(bank)
    let rx = -vz, rz = vx; const rl = Math.hypot(rx, rz) || 1; rx /= rl; rz /= rl;
    const ux = -rz * vy, uy = rz * vx - rx * vz, uz = rx * vy; // r × v (ry = 0)
    const cb = Math.cos(s.bank), sb = Math.sin(s.bank);
    const lx = ux * cb + rx * sb, ly = uy * cb, lz = uz * cb + rz * sb;
    const side = q * a.S * 0.25 * s.beta;   // ラダーによる横力（滑り）

    const fx = L * lx - D * vx + T * vx + side * rx + E.x;
    const fy = L * ly - D * vy + T * vy + E.y;
    const fz = L * lz - D * vz + T * vz + side * rz + E.z;
    s.g = L / W;

    s.vx += fx / mass * dt;
    s.vy += (fy / mass - G) * dt;
    s.vz += fz / mass * dt;
    // 自転：機体ごと鉛直軸まわりに回る（進む向きの水平成分を旋転の速さで回す）
    if (s.spin !== 0) {
      const cs = Math.cos(s.spin * dt), sn2 = Math.sin(s.spin * dt);
      const e = s.vx - wind.x, n = -(s.vz - wind.z);
      s.vx = wind.x + e * cs + n * sn2; s.vz = wind.z - (n * cs - e * sn2);
    }
    s.x += s.vx * dt; s.y += s.vy * dt; s.z += s.vz * dt;

    ax = s.vx - wind.x; ay = s.vy - wind.y; az = s.vz - wind.z;
    V = Math.hypot(ax, ay, az);
    s.airspeed = V; s.ias = V * sigma;
    const hv1 = Math.atan2(ax, -az);
    s.heading = hv1 + s.beta;
    const gamma = Math.asin(Math.max(-1, Math.min(1, ay / Math.max(V, 0.1))));
    if (a.aerobatic) {
      // 宙返りの頂点（真上・真下を越える）で飛行方向の水平成分が反転したら、傾きの基準も裏返る（bank + π）
      if (Math.abs(wrapPi(hv1 - hv0)) > Math.PI / 2 && Math.abs(gamma) > 1.0) s.bank = wrapPi(s.bank + Math.PI);
      s.pitch = gamma + (s.alpha - 0.03) * Math.cos(s.bank);   // 背面では迎角の分だけ機首が下がる
    } else {
      s.pitch = gamma + s.alpha - 0.03;
    }
    s.maxAgl = Math.max(s.maxAgl, agl);

    // 接地判定
    const g2 = env.height(s.x, s.z) + a.gearH;
    if (s.y <= g2) {
      const { along, cross } = runwayCoords(s.x, s.z);
      const sink = -s.vy;
      const hx = Math.sin(s.heading), hz = -Math.cos(s.heading);
      // アシスト時は偏流を機体が自動で消したものとして扱う（横滑りを残さない）
      const gs = Math.max(0, s.vx * hx + s.vz * hz), slide = assist ? 0 : s.vx * -hz + s.vz * hx;
      // 記録するのは最初の接地の場所と、いちばん強かった接地の沈下率・傾き・偏流
      if (!s.touchdown) {
        s.touchdown = { vs: 0, bank: 0, speed: 0, groundSpeed: 0, drift: 0, onRunway: Math.abs(along) < RUNWAY_LENGTH / 2 && Math.abs(cross) < RUNWAY_WIDTH / 2,
          along, cross, gearUp: s.gearUp, bounces: 0, heading: s.heading, swing: 0, wingDrag: false };
      }
      const td = s.touchdown;
      if (td.speed === 0 || sink > -td.vs) {
        td.vs = s.vy; td.bank = s.bank; td.speed = s.airspeed; td.groundSpeed = Math.hypot(s.vx, s.vz); td.drift = Math.atan2(slide, Math.max(gs, 1));
      }
      s.y = g2;
      if (sink > 1.2 && sink <= 3.5 && s.bounces < 3 && !s.gearUp) {
        // 強い接地：脚とタイヤが縮んで押し返し、跳ね上がる（バウンド）。慌てて操縦桿を押すと次はもっと強く当たる
        s.bounces++; td.bounces = s.bounces;
        s.vy = sink * 0.45; s.vx *= 0.97; s.vz *= 0.97;
      } else {
        s.onGround = true;
        // 前後・左右の速度はそのまま地上へ引き継ぐ（偏流が残っていれば横へ滑る）
        s.vx = hx * gs - hz * slide; s.vz = hz * gs + hx * slide; s.vy = 0;
        s.alpha = a.groundAlpha; s.spin = 0;
        td.heading = s.heading;
      }
    }
  }

  // 総エネルギー（TE）補正付き昇降計：vy + V·dV/dt / g、計器の遅れ 0.6 s
  const dV = (s.airspeed - s.prevV) / dt;
  s.prevV = s.airspeed;
  s.teRaw = s.onGround ? 0 : s.vy + s.airspeed * dV / G;
  s.te += (Math.max(-12, Math.min(12, s.teRaw)) - s.te) * Math.min(1, dt / 0.6);
  s.distance += Math.hypot(s.vx, s.vz) * dt;
  s.time += dt;
  return s;
}

export function stallSpeed(a, mass = a.mass) { return Math.sqrt(2 * mass * G / (RHO * a.S * a.CLmax)); }
export function clampTrim(s, v) { s.trim = Math.max(stallSpeed(s.a, totalMass(s)) * 1.15, Math.min(s.a.vne * 0.8, v)); return s.trim; }
