// 機体の定常滑空ポーラー（速度ごとの沈下率と滑空比）を飛行モデルの係数から計算する。
//   node scripts/polar.mjs glider|dimona ['{"mass":700}']
import { AIRCRAFT, profileCD } from '../src/sim/flight.js';
export function apolar(a, kmhList, extra = {}) {
  a = { ...a, ...extra };
  return kmhList.map(kmh => {
    const V = kmh / 3.6; let g = 0.03;
    for (let i = 0; i < 20; i++) { const CL = 2 * a.mass * 9.81 * Math.cos(g) / (1.225 * a.S * V * V); const CD = profileCD(a, CL) + a.k * CL * CL; g = Math.atan(CD / CL); }
    const CL = 2 * a.mass * 9.81 * Math.cos(g) / (1.225 * a.S * V * V);
    return { kmh, CL: +CL.toFixed(3), sink: +(V * Math.sin(g)).toFixed(2), LD: +(1 / Math.tan(g)).toFixed(1), stall: CL > a.CLmax };
  });
}
if (process.argv[2]) {
  const a = { ...AIRCRAFT[process.argv[2]], ...JSON.parse(process.argv[3] || '{}') };
  const vs = Math.sqrt(2 * a.mass * 9.81 / (1.225 * a.S * a.CLmax)) * 3.6;
  console.log('Vs', vs.toFixed(0), 'km/h');
  for (const r of apolar(a, [70, 75, 80, 90, 100, 110, 120, 140, 160, 180, 200])) console.log(r.kmh, r.CL, 'sink', r.sink, 'L/D', r.LD, r.stall ? 'STALL' : '');
}
