// 大気モデル：平均風（高度による変化）、乱気流、上昇気流（周囲の下降気流と風下への傾き付き）。
// JS 版 src/sim/atmosphere.js の移植。
#pragma once
#include <vector>

namespace sekiyado {

// period > 0 の気流は寿命を持ち、生まれ直すたびに発生源のまわりで位置と強さが変わる（period=0 は常にある固定の気流）
struct Thermal { double x, z, r, w, phase; double period = 0, t0 = 0; };

// 上昇気流の今の状態（JS 版 thermalPhase）
struct ThermalPhase { double env = 0, ox = 0, oz = 0, top = 0, age = 0; bool unlimited = false; };

double DiurnalFactor(double hour);       // 日射による強さ（0〜1）
double CloudBaseForHour(double hour);    // 時刻ごとの雲底（対地）[m]
double ThermalStrength(double zeta);     // 対流の層の中での上昇気流の強さ（zeta＝対地高度／雲底）
double ThermalWidth(double zeta);        // 上昇気流の太さ（半径の倍率）
void GetThermalPhase(const Thermal& t, double time, double cloudBase, ThermalPhase& out);

struct AtmosphereSettings {
  double windSpeed = 0;      // m/s
  double windFromDeg = 0;    // 風が吹いてくる方位 [deg]
  double thermalScale = 1;
  double turbulence = 0.5;
  double cloudBase = 1350;   // m（時刻から決めるときは CloudBaseForHour(hour) を入れる）
  double hour = -1;          // 0 以上なら日射で上昇気流の強さが変わる
  double windVeerDeg = 20;   // 地表から高度 1000 m までに風向が時計回りに変わる角度 [deg]
  std::vector<Thermal> thermals;   // 空なら練習用の固定 6 か所
};

struct WindSample { double x = 0, y = 0, z = 0, lift = 0, roll = 0; };

class Atmosphere {
 public:
  explicit Atmosphere(const AtmosphereSettings& s = AtmosphereSettings());

  double Profile(double agl) const;
  double WindTo(double agl) const;      // 高度（対地）での風が吹いていく方位 [rad]
  double Gustiness(double agl) const;   // 乱気流の強さ（設定 turbulence に掛ける前の値）
  void ThermalCenter(const Thermal& t, double agl, double& cx, double& cz) const;
  double Lift(double x, double z, double agl, double time) const;
  void Wind(double x, double z, double agl, double time, WindSample& out) const;

  const std::vector<Thermal>& Thermals() const { return thermals_; }
  double WindSpeed() const { return windSpeed_; }
  double CloudBase() const { return cloudBase_; }
  double Diurnal() const { return diurnal_; }

 private:
  double windSpeed_, windFrom_, veer_, thermalScale_, turbulence_, cloudBase_, diurnal_;
  std::vector<Thermal> thermals_;
};

}  // namespace sekiyado
