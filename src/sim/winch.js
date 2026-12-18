// ウインチ曳航：滑走路の南端に置いたウインチが索を巻き取り、グライダーを凧のように引き上げる。
// 索の張力はウインチのエンジン特性（低速は最大張力、速くなると出力で頭打ち）とウインチマンの操作で決まり、
// 外力としてグライダーの運動方程式に入る（flight.js の env.ext）。グライダーは自分で操縦して上昇姿勢を作る。
// 索の角度（グライダーから見たウインチの俯角）が 68° を超えるか、ウインチの真上近くまで来ると自動で離脱する。
import { TAKEOFF_HEADING } from './flight.js';
import { G } from './atmosphere.js';

export const WINCH = {
  cable: 1100,          // 発航点からウインチまで [m]（RWY 18 の北端から南端の手前まで）
  maxTensionG: 1.3,     // 最大張力（機体重量の倍数）。弱リンクより低く抑える
  power: 140000,        // ウインチの出力 [W]
  targetIas: 29,        // ウインチマンが狙うグライダーの速度 [m/s]（約 105 km/h）
  releaseAngle: 68 * Math.PI / 180,
  hookUp: 0.35          // 重心フックの高さ（機体基準点から下へ [m]）
};

// 発航点 (x, z) からウインチまでは離陸方向に cable [m]
export function createWinch(height, x, z) {
  const hx = Math.sin(TAKEOFF_HEADING), hz = -Math.cos(TAKEOFF_HEADING);
  const wx = x + hx * WINCH.cable, wz = z + hz * WINCH.cable;
  return { x: wx, z: wz, y: height(wx, wz) + 1.2, attached: true, throttle: 0, tension: 0, angle: 0,
    reelSpeed: 0, length: WINCH.cable, time: 0, releaseX: 0, releaseY: 0, releaseZ: 0, releaseTime: -1, reason: '' };
}

const smooth = t => { t = Math.max(0, Math.min(1, t)); return t * t * (3 - 2 * t); };

/**
 * 1 ステップ分の索の張力 [N] を求め、外力ベクトル out {x, y, z} に入れる。自動離脱したら attached = false。
 */
export function stepWinch(w, s, dt, out) {
  out.x = out.y = out.z = 0;
  if (!w.attached) return out;
  w.time += dt;
  const hy = s.y - WINCH.hookUp;
  const dx = w.x - s.x, dy = w.y - hy, dz = w.z - s.z;
  const horiz = Math.hypot(dx, dz), L = Math.hypot(horiz, dy);
  const ux = dx / L, uy = dy / L, uz = dz / L;
  w.length = L;
  w.angle = Math.atan2(-dy, horiz);                // 索の俯角（グライダーが高いほど大きい）
  w.reelSpeed = s.vx * ux + s.vy * uy + s.vz * uz;  // 索を巻き取る速さ
  // 離脱：索の角度が大きい、ウインチの手前 80 m、または索がたるむ（グライダーがウインチより速く近づく）
  if (!s.onGround && (w.angle > WINCH.releaseAngle || horiz < 80)) { releaseWinch(w, s, 'auto'); return out; }
  // ウインチマン：最初の 2 秒でいっぱいまで開け、浮いたら速度を見て加減。索が立ってきたら絞る
  let cmd = 1;
  if (s.ias > 15) cmd = Math.max(0.15, Math.min(1, 0.6 + 0.1 * (WINCH.targetIas - s.ias)));
  cmd *= 1 - 0.75 * smooth((w.angle - 45 * Math.PI / 180) / (20 * Math.PI / 180));
  const rate = w.time < 2 ? 0.6 : 1.2;
  w.throttle += Math.max(-rate * dt, Math.min(rate * dt, cmd - w.throttle));
  // エンジン特性：張力 = min(最大張力, 出力 / 巻き取り速度)
  const Tmax = WINCH.maxTensionG * (s.a.mass + s.ballast) * G;
  const T = w.throttle * Math.min(Tmax, WINCH.power / Math.max(1, w.reelSpeed));
  w.tension = T;
  out.x = ux * T; out.y = uy * T; out.z = uz * T;
  return out;
}

export function releaseWinch(w, s, reason) {
  if (!w?.attached) return false;
  w.attached = false; w.tension = 0; w.reason = reason;
  w.releaseX = s.x; w.releaseY = s.y - WINCH.hookUp; w.releaseZ = s.z; w.releaseTime = w.time;
  return true;
}

// 重心フックなので、索に引かれると機首が上がろうとする（地上滑走中は強く、浮いた後は弱く）。スティック前後の入力に足す
export function winchPitchBias(w, s) {
  if (!w?.attached) return 0;
  const k = w.tension / (WINCH.maxTensionG * (s.a.mass + s.ballast) * G);
  return k * (s.onGround ? 0.45 : 0.08);
}

// 初心者向けアシスト：浮いたら徐々に上昇姿勢（ピッチ約 35°）へ。返り値はスティック前後の入力
export function winchAssistPitch(w, s) {
  if (!w?.attached || s.onGround) return 0;
  // 浮揚直後は 5 m まで機首を抑え、そこから 3 秒ほどかけて上昇姿勢へ（急な引き起こしは失速・索切れのとき危険）
  const agl = s.y - w.y;
  const target = Math.min(0.6, 0.1 + agl * 0.012) * (1 - smooth((w.angle - 1.0) / 0.2));
  let p = (target - s.pitch) * 3;
  if (s.ias < 24) p -= (24 - s.ias) * 0.3;   // 遅すぎるときは機首を下げる
  return Math.max(-1, Math.min(1, p));
}
