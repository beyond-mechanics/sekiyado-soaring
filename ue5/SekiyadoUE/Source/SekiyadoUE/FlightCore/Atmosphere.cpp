#include "Atmosphere.h"
#include "FlightMath.h"
#include <cmath>

namespace sekiyado {

namespace {
// 練習用に位置を固定した上昇気流（JS 版 FIXED_THERMALS と同じ）
const Thermal kFixedThermals[] = {
  { -900, -900, 260, 3.0, 0 },
  { 1250, 500, 300, 3.5, 0 },
  { 500, -2000, 230, 2.6, 0 },
  { -2600, 1800, 280, 2.8, 0 },
  { 2900, -2700, 320, 3.2, 0 },
  { -1800, -3600, 250, 2.4, 0 },
};
}  // namespace

double DiurnalFactor(double hour) { return Smooth((hour - 8.5) / 3) * Smooth((18 - hour) / 3); }
double CloudBaseForHour(double hour) { return 700 + 800 * Smooth((hour - 9) / 5); }
double ThermalStrength(double zeta) { return (0.4 + 0.6 * Smooth(zeta / 0.35)) * (1 - 0.3 * Smooth((zeta - 0.6) / 0.3)); }
double ThermalWidth(double zeta) { return 0.55 + 0.45 * Smooth(zeta / 0.4); }

void GetThermalPhase(const Thermal& t, double time, double cloudBase, ThermalPhase& out) {
  if (!(t.period > 0)) {
    out.env = 0.85 + 0.15 * std::sin(time * 0.01 + t.phase);
    out.ox = 0; out.oz = 0; out.top = 0; out.unlimited = true; out.age = 0.4;
    return;
  }
  const double u = (time + t.t0) / t.period, k = std::floor(u), cyc = u - k;
  out.age = cyc; out.unlimited = false;
  out.env = cyc < 0.8 ? std::pow(std::sin(kPi * cyc / 0.8), 0.7) * (0.7 + 0.6 * Hash(k * 3.7 + t.z * 0.01)) : 0;
  out.ox = (Hash(k * 7.13 + t.x * 0.01) - 0.5) * t.r * 1.2;
  out.oz = (Hash(k * 5.31 + t.z * 0.013) - 0.5) * t.r * 1.2;
  out.top = cloudBase * Min(1, cyc / 0.22);
}

Atmosphere::Atmosphere(const AtmosphereSettings& s)
    : windSpeed_(s.windSpeed), windFrom_(s.windFromDeg * kPi / 180), veer_(s.windVeerDeg * kPi / 180), thermalScale_(s.thermalScale),
      turbulence_(s.turbulence), cloudBase_(s.cloudBase), diurnal_(s.hour >= 0 ? DiurnalFactor(s.hour) : 1) {
  const double k = thermalScale_ * diurnal_;
  if (k > 0) {
    if (s.thermals.empty()) {
      for (const Thermal& t : kFixedThermals) thermals_.push_back({ t.x, t.z, t.r, t.w * k, Hash(t.x) * 6.28 });
    } else {
      for (const Thermal& t : s.thermals) thermals_.push_back({ t.x, t.z, t.r, t.w * k, Hash(t.x) * 6.28, t.period, t.t0 });
    }
  }
}

// 高度（対地）での平均風の倍率：対数則、10 m で 1.0、300 m で約 1.6。その上は 1000 m ごとに +0.25（2300 m まで）
double Atmosphere::Profile(double agl) const {
  const double z0 = 0.05, h = Max(1, Min(300, agl));
  return std::log(h / z0) / std::log(10 / z0) + 0.00025 * Max(0, Min(2000, agl - 300));
}

// 高度（対地）での風が吹いていく方位 [rad]。地表から 1000 m までに veer だけ時計回りに変わる
double Atmosphere::WindTo(double agl) const { return windFrom_ + kPi + veer_ * Smooth(agl / 1000); }

// 上昇気流中心は風に流されて高度とともに風下へずれる（向きは半分の高さの風向）
void Atmosphere::ThermalCenter(const Thermal& t, double agl, double& cx, double& cz) const {
  const double drift = windSpeed_ * Profile(agl) * agl / 2.5, to = WindTo(agl * 0.5);
  cx = t.x + std::sin(to) * drift; cz = t.z - std::cos(to) * drift;
}

double Atmosphere::Lift(double x, double z, double agl, double time) const {
  double w = 0;
  if (thermals_.empty()) return 0;
  const double ramp = Min(1, Max(0, agl) / 160);
  const double top = 1 - Smooth((agl - cloudBase_ * 0.82) / (cloudBase_ * 0.18));
  if (top <= 0) return 0;
  const double zeta = Max(0, agl) / cloudBase_, strength = ThermalStrength(zeta), width = ThermalWidth(zeta);
  ThermalPhase ph;
  for (const Thermal& t : thermals_) {
    double cx, cz; ThermalCenter(t, agl, cx, cz);
    GetThermalPhase(t, time, cloudBase_, ph);
    if (ph.env <= 0) continue;
    const double d = std::hypot(x - cx - ph.ox, z - cz - ph.oz), r = t.r * width;
    if (d > r * 3.2) continue;
    // 泡の先端より上にはまだ届いていない
    const double reach = ph.unlimited ? 1 : 1 - Smooth((agl - ph.top) / 150);
    if (reach <= 0) continue;
    const double core = std::exp(-(d * d) / (r * r));
    const double rr = d - 1.7 * r, rw = 0.55 * r;
    const double ring = std::exp(-(rr * rr) / (rw * rw));
    w += t.w * strength * ph.env * reach * (core - 0.32 * ring);
  }
  // 熱的な一般沈下（気流のない場所はわずかに下降）
  return (w - 0.12 * thermalScale_ * diurnal_) * ramp * top;
}

// 乱気流の強さ：静かな空気の乱れ＋風による地表近くの乱れ＋日射による対流の乱れ
double Atmosphere::Gustiness(double agl) const {
  const double mech = 0.1 * windSpeed_ * std::exp(-agl / 300);
  const double conv = 0.3 * Min(1.5, thermalScale_ * diurnal_) * (1 - 0.7 * Smooth((agl - cloudBase_) / 200));
  return 0.12 + mech + conv;
}

void Atmosphere::Wind(double x, double z, double agl, double time, WindSample& out) const {
  const double m = windSpeed_ * Profile(agl), to = WindTo(agl);
  const double turb = turbulence_ * Gustiness(agl) * (agl < 2 ? 0.2 : 1);
  const double nx = Noise1(time * 0.9 + x * 0.004, 1) * 0.6 + Noise1(time * 2.7 + z * 0.01, 2) * 0.4;
  const double nz = Noise1(time * 0.8 + z * 0.004, 3) * 0.6 + Noise1(time * 2.3 + x * 0.01, 4) * 0.4;
  const double ny = Noise1(time * 1.1 + (x + z) * 0.006, 5) * 0.7 + Noise1(time * 3.1, 6) * 0.3;
  const double lift = Lift(x, z, agl, time);
  // 上昇気流の中は乱れが強い
  const double tb = turb * (1 + Min(1.5, std::fabs(lift) * 0.35));
  out.x = std::sin(to) * m + nx * tb;
  out.z = -std::cos(to) * m + nz * tb;
  out.y = lift + ny * tb * 0.8 * Min(1, agl / 30);
  out.lift = lift;
  // 突風で左右の翼の揚力がずれて機体が揺すられる（ロール速度 [rad/s] として与える）
  out.roll = Noise1(time * 1.7 + x * 0.008, 7) * tb * 0.05 * Min(1, agl / 20);
}

}  // namespace sekiyado
