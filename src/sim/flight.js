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
export const AIRCRAFT = {
  glider: {
    name: 'Duo Discus T（複座）', mass: 620, S: 16.4, span: 20, CLa: 5.6, alpha0: -0.045, CLmax: 1.5,
    CD0: 0.00874, k: 0.01414, CLhi: 1.0, kHi: 0.04, CLlo: 0.4, kLo: 0.025, CDbrake: 0.08, trim: 25, vne: 69.4, gearH: 0.95, groundAlpha: 0.06,
    mu: 0.07, brakeMu: 0.35, rollRate: 0.45, rollTau: 0.5, power: 0, staticThrust: 0
  },
  dimona: {
    name: 'SUPER DIMONA TC100', mass: 770, S: 15.3, span: 16.3, CLa: 5.3, alpha0: -0.04, CLmax: 1.75,
    CD0: 0.016, k: 0.0215, CLhi: 1.1, kHi: 0.03, CLlo: 0.35, kLo: 0.02, CDbrake: 0.07, trim: 28, vne: 72, gearH: 1.25, groundAlpha: 0.02,
    mu: 0.06, brakeMu: 0.35, rollRate: 0.6, rollTau: 0.4, power: 73500, propEff: 0.58, staticThrust: 2100
  },
  // Extra 330LX（タンデム複座の曲技機、Lycoming AEIO-580 315 hp）：翼幅 7.5 m、翼面積 10.7 m²、2 名で約 870 kg、対称翼。
  //   失速 約 115 km/h、水平最大 約 340 km/h、VNE 407 km/h、ロール 200°/s 程度（実機は 400°/s 超、キーボードで扱える速さに）。
  //   エアブレーキは無い（CDbrake 0、B／A は地上の車輪ブレーキだけ）
  extra: {
    name: 'Extra 330LX（曲技機）', mass: 870, S: 10.7, span: 7.5, CLa: 4.6, alpha0: 0, CLmax: 1.25,
    CD0: 0.031, k: 0.081, CLhi: 0.9, kHi: 0.02, CLlo: -1, kLo: 0, CDbrake: 0, trim: 50, vne: 113, gearH: 1.12, groundAlpha: 0.10,
    mu: 0.05, brakeMu: 0.4, rollRate: 3.5, rollTau: 0.12, power: 235000, propEff: 0.8, staticThrust: 6500, aerobatic: true
  },
  // 九州飛行機 J7W1 震電（1945 年の試作局地戦闘機。エンテ型・推進式）：全幅 11.114 m、全長 9.66 m、主翼面積 20.5 m²、
  //   正規全備 4,928 kg、ハ43-42（離昇 2,130 hp、二段過給で 8,400 m で 1,660 hp）、6 翅 直径 3.4 m の推進式プロペラ。
  //   計画値：最大 750 km/h（高度 8,700 m）、8,000 m まで 10 分 40 秒。試作 1 号機は 1945-08-03 に初飛行、計 3 回・約 45 分だけ飛んだ。
  //   CD0・k・CLmax・フラップ・VNE は資料が無いので同時代の戦闘機からの推定。B／A は着陸フラップ（揚力 +0.6）。
  //   critAlt：過給機の全開高度（ここまでは出力が落ちない）。torqueYaw：離陸滑走で右へ取られる（試験飛行の記録）
  shinden: {
    name: '震電 J7W1（試作戦闘機）', mass: 4928, S: 20.5, span: 11.114, CLa: 4.8, alpha0: -0.02, CLmax: 1.35,
    CD0: 0.020, k: 0.066, CLhi: 1.0, kHi: 0.02, CLlo: -1, kLo: 0, CDbrake: 0.03, flapCL: 0.6, CDgear: 0.012, trim: 85, vne: 200, gearH: 2.15, groundAlpha: 0.03,
    mu: 0.04, brakeMu: 0.35, rollRate: 1.4, rollTau: 0.25, power: 1300000, propEff: 0.82, staticThrust: 17000, critAlt: 8400, torqueYaw: 0.05, aerobatic: true
  },
  // HondaJet HA-420（ホンダの小型ビジネスジェット）：全幅 12.12 m、全長 12.99 m、主翼面積 約 17.3 m²（縦横比 8.5）、
  //   最大離陸重量 4,853〜5,034 kg（ここでは 2 名・燃料 6 割の 4,400 kg）、GE Honda HF120 ×2（各 2,050 lbf ≒ 9.1 kN）。
  //   最大巡航 422 kt（約 780 km/h）、運用限界 270 KIAS・M0.72、最大運用高度 43,000 ft。主翼の上にエンジン（OTWEM）。
  //   jet：推力は速度でほぼ変わらず高度とともに減る（ターボファン）。B／A は二重隙間フラップ（着陸 50°で揚力 +0.85）
  hondajet: {
    name: 'HondaJet HA-420（ビジネスジェット）', mass: 4400, S: 17.3, span: 12.12, CLa: 5.2, alpha0: -0.03, CLmax: 1.5,
    CD0: 0.024, k: 0.047, CLhi: 1.1, kHi: 0.02, CLlo: -1, kLo: 0, CDbrake: 0.05, flapCL: 0.85, CDgear: 0.015, trim: 85, vne: 139, gearH: 1.25, groundAlpha: 0.02,
    mu: 0.025, brakeMu: 0.4, rollRate: 0.8, rollTau: 0.45, power: 1, staticThrust: 18200, jet: true
  }
};

function wrapPi(x) { return x - 2 * Math.PI * Math.floor((x + Math.PI) / (2 * Math.PI)); }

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
    heading: opts.heading, bank: 0, pitch: 0, alpha: 0, beta: 0, p: 0,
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
  s.alpha = trimAlpha(s.a, s.trim);
}

export function trimAlpha(a, v) {
  const CL = 2 * a.mass * G / (RHO * a.S * v * v);
  return CL / a.CLa + a.alpha0;
}

// flap：フラップの下げ具合 0〜1（flapCL のある機体だけ。揚力曲線が flapCL だけ上へずれる）
function CLof(a, alpha, flap = 0) {
  const dCL = (a.flapCL || 0) * flap, CLmax = a.CLmax + dCL, alpha0 = a.alpha0 - dCL / a.CLa;
  const stallA = CLmax / a.CLa + alpha0;
  if (alpha <= stallA) return { CL: a.CLa * (alpha - alpha0), stall: 0 };
  const over = alpha - stallA;
  return { CL: Math.max(0.75, CLmax - over * 4.0), stall: Math.min(1, over / 0.06) };
}

/**
 * 1 ステップ進める。
 * input: { roll, pitch, yaw }  (-1..1)   assist: bool
 * env:   { atmo, height(x,z) }
 */
export function stepFlight(s, input, dt, env, assist) {
  const a = s.a, atmo = env.atmo, E = env.ext || NO_FORCE;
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
    const hx = Math.sin(s.heading), hz = -Math.cos(s.heading);
    let gs = s.vx * hx + s.vz * hz;                       // 対地速度（機軸方向）
    const Va = Math.max(0, gs - (wind.x * hx + wind.z * hz)); // 機軸方向の対気速度
    // 昇降舵：一定速度以上で機首上げ可能
    const authority = Math.min(1, Math.max(0, (Va * sigma - 12) / 10));
    s.beta += (0 - s.beta) * Math.min(1, dt * 4); s.p = 0;
    const alphaCmd = a.groundAlpha + Math.max(0, input.pitch) * 0.17 * authority;
    s.alpha += (alphaCmd - s.alpha) * Math.min(1, dt * 3);
    const { CL } = CLof(a, s.alpha, flap);
    const q = 0.5 * rho * Va * Va;
    const L = q * a.S * CL, D = q * a.S * (profileCD(a, CL) + a.k * CL * CL + brakeCD);
    const W = a.mass * G, N = Math.max(0, W - L - E.y);
    // 車輪ブレーキ：フラップのある機体は別のブレーキ（wheelBrake）、ほかはエアブレーキと同じ操作
    const mu = a.mu + (a.flapCL ? s.wheelBrake : s.brake) * a.brakeMu;
    const fr = gs > 0.05 ? mu * N : 0;
    const acc = (T + E.x * hx + E.z * hz - D - fr) / a.mass;
    gs = Math.max(0, gs + acc * dt);
    // 方向：ラダー／前輪（左右キー＋ラダーキー）
    const steer = (input.roll * 0.9 + input.yaw) * 0.32 * Math.min(1, gs / 4 + 0.15);
    s.heading += steer * dt;
    if (a.torqueYaw) s.heading += a.torqueYaw * T / a.staticThrust * dt;   // 強いプロペラの反トルクで機首が取られる
    s.bank += (0 - s.bank) * Math.min(1, dt * 4);
    s.vx = Math.sin(s.heading) * gs; s.vz = -Math.cos(s.heading) * gs; s.vy = 0;
    s.x += s.vx * dt; s.z += s.vz * dt;
    s.y = env.height(s.x, s.z) + a.gearH;
    s.pitch = s.alpha - a.groundAlpha * 0.5;
    s.airspeed = Va; s.ias = Va * sigma; s.stall = 0; s.g = 1;
    s.wheelSpin += gs * dt / 0.3;
    // 離陸：揚力が重量を上回ったら浮揚
    if (L + E.y > W * 1.02 && Va * sigma > 15) { s.onGround = false; s.vy = 0.3; s.y += 0.05; s.hasFlown = true; s.touchdown = null; }
  } else {
    // ---- 空中 ----
    if (V < 3) { V = 3; }
    const vx = ax / V, vy = ay / V, vz = az / V;
    // 迎角：トリム迎角 ± スティック（一次遅れ）
    const aTrim = trimAlpha(a, s.trim);
    const alphaCmd = aTrim + (input.pitch >= 0 ? input.pitch * 0.17 : input.pitch * 0.2);
    // 速度（動圧）が低いと舵の効きが落ちる
    const ias = V * sigma, eff = Math.min(1, ias / 18);
    s.alpha += (alphaCmd - s.alpha) * Math.min(1, dt * 3.2 * eff);
    const { CL, stall } = CLof(a, s.alpha, flap);
    s.stall = stall;
    const q = 0.5 * rho * V * V;
    const L = q * a.S * CL;
    // 地面効果：翼幅程度の高さ以下で誘導抗力が減る（McCormick の近似）
    const hb = Math.max(0.05, (agl + a.gearH) / a.span), ge = (16 * hb * hb) / (1 + 16 * hb * hb);
    const CD = profileCD(a, CL) + a.k * ge * CL * CL + brakeCD + (a.CDgear && !s.gearUp ? a.CDgear : 0)
      + stall * 0.09 + Math.abs(s.beta) * 0.03 + s.beta * s.beta * 0.5;
    const D = q * a.S * CD;
    // 横・方向
    const effV = Math.min(1, ias / 20);
    // 横滑り角 beta（機首が飛行方向より右で正）：ラダー、補助翼の逆偏揺れ（揚力係数が大きい低速ほど強い）、風見安定で戻る。
    // アシスト時はラダーを自動で合わせる（逆偏揺れなし）。
    let betaCmd = input.yaw * 0.12 * effV;
    if (!assist) betaCmd -= 0.09 * s.aileron * Math.min(1.2, CL);
    s.beta += (betaCmd - s.beta) * Math.min(1, dt * 2.5 * Math.max(0.3, effV));
    // 左右の翼にかかる上昇気流の差（翼幅の両端で比べる）：強い側の翼が持ち上がる
    const hs = a.span * 0.5, rgx = Math.cos(s.heading), rgz = Math.sin(s.heading);
    const wl = atmo.lift(s.x - rgx * hs, s.z - rgz * hs, Math.max(0, agl), s.time), wr = atmo.lift(s.x + rgx * hs, s.z + rgz * hs, Math.max(0, agl), s.time);
    const disturb = (wl - wr) / a.span + wind.roll;
    if (assist && !a.aerobatic) {
      const target = input.roll * 0.95, b0 = s.bank;
      s.bank += (target - s.bank) * Math.min(1, dt * 1.6 * effV) + disturb * 0.3 * dt;
      s.p = (s.bank - b0) / dt;
    } else {
      // ロール速度 p：補助翼の指示へ時定数 rollTau で近づく（慣性と減衰）。上反角効果（横滑りで傾く）、
      // 長い翼の旋回で外側の翼が速く揚力が大きいことによるオーバーバンク傾向、突風・上昇気流の差を足す。
      const pCmd = input.roll * a.rollRate * effV * (1 - stall * 0.5)
        + 0.8 * s.beta * effV + 0.02 * Math.sin(2 * s.bank) * a.span / Math.max(V, 10) + disturb;
      s.p += (pCmd - s.p) * Math.min(1, dt / a.rollTau);
      s.bank += s.p * dt;
    }
    // 失速時は片翼が落ちる
    if (stall > 0.4) s.bank += Math.sin(s.time * 0.7 + 1.3) * stall * 0.9 * dt;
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
    s.g = L / (a.mass * G);

    s.vx += fx / a.mass * dt;
    s.vy += (fy / a.mass - G) * dt;
    s.vz += fz / a.mass * dt;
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
      s.touchdown = {
        vs: s.vy, bank: s.bank, speed: s.airspeed, groundSpeed: Math.hypot(s.vx, s.vz),
        onRunway: Math.abs(along) < RUNWAY_LENGTH / 2 && Math.abs(cross) < RUNWAY_WIDTH / 2, along, cross, gearUp: s.gearUp
      };
      s.onGround = true; s.y = g2;
      // 機軸方向へ速度をそろえる
      const gs = Math.max(0, s.vx * Math.sin(s.heading) - s.vz * Math.cos(s.heading));
      s.vx = Math.sin(s.heading) * gs; s.vz = -Math.cos(s.heading) * gs; s.vy = 0;
      s.alpha = a.groundAlpha;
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

export function stallSpeed(a) { return Math.sqrt(2 * a.mass * G / (RHO * a.S * a.CLmax)); }
export function clampTrim(s, v) { s.trim = Math.max(stallSpeed(s.a) * 1.15, Math.min(s.a.vne * 0.8, v)); return s.trim; }
