// 質点＋姿勢の簡易6自由度風モデル。JS 版 src/sim/flight.js の移植。
// 力：揚力（迎角から CL）、抗力（極曲線 CD0 + k·CL² + エアブレーキ）、推力、重力、車輪の転がり抵抗。
// スティック前後 = 迎角の指示（手を離すとトリム迎角＝トリム速度に戻る、実機と同じ速度安定）。
#pragma once
#include <functional>
#include <string>
#include "Atmosphere.h"

namespace sekiyado {

struct AircraftParams {
  std::string id, name;
  double mass, S, span, CLa, alpha0, CLmax;
  double CD0, k, CDbrake, trim, vne, gearH, groundAlpha;
  double mu, brakeMu, rollRate, power, propEff, staticThrust;
  double rollTau;                       // ロール応答の時定数 [s]
  double CLhi, kHi, CLlo, kLo;          // 層流バケットの外で増える形状抗力（JS 版 profileCD）
  // 以下は JS 版 AIRCRAFT の説明を参照（どれも推定）
  double spinRate;                      // 自転（スピン）の旋転の速さの目安 [rad/s]。0 なら自転しない
  double brakeLift;                     // エアブレーキ全開で失う揚力の割合
  bool monoWheel;                       // 主輪が 1 個（地上では補助翼で翼を水平に保つ）
  double tipAngle;                      // 翼端が地面に着く傾き [rad]
  double loopGain;                      // 横滑りしたときの偏揺れ（正＝グラウンドループしやすい）
  double ballastMax;                    // 水バラストの最大量 [kg]
};
double ProfileCD(const AircraftParams& a, double CL);

// JS 版 AIRCRAFT と同じ値。今後は共通 JSON（ue5/data/aircraft.json）から読む予定。
const AircraftParams& GliderParams();   // Duo Discus T（複座）
const AircraftParams& DimonaParams();   // SUPER DIMONA TC100
const AircraftParams* FindAircraft(const std::string& id);

constexpr double kRunwayHeading = -0.131;   // RWY 36 の方位（北から時計回り, rad）
// 離陸・着陸の向き：普段は RWY 18（北端から南へ）。JS 版 flight.js の TAKEOFF_HEADING と同じ
constexpr double kTakeoffHeading = kRunwayHeading + 3.14159265358979323846;
constexpr double kRunwayLength = 1500, kRunwayWidth = 90;

void RunwayCoords(double x, double z, double& along, double& cross);
bool InRunway(double x, double z);

struct EngineState { bool on = false; double throttle = 0, rpm = 0; };

struct Touchdown {
  bool valid = false;
  double vs = 0, bank = 0, speed = 0, groundSpeed = 0;
  bool onRunway = false;
  double along = 0, cross = 0;
  double drift = 0;        // 接地時の偏流（機首と進む向きの差）[rad]
  int bounces = 0;         // 跳ねた回数
  double heading = 0;      // 接地したときの機首方位
  double swing = 0;        // 着陸滑走で機首が振れた最大の角度 [rad]（グラウンドループの判定）
  bool wingDrag = false;   // 翼端が地面を擦った
};

struct FlightState {
  const AircraftParams* a = nullptr;
  double x = 0, y = 0, z = 0, vx = 0, vy = 0, vz = 0;
  double heading = 0, bank = 0, pitch = 0, alpha = 0, beta = 0, p = 0;   // p：ロール速度 [rad/s]
  double spin = 0;      // 自転（スピン）の旋転の速さ [rad/s]（右回りが正）
  double ballast = 0;   // 水バラスト [kg]
  int bounces = 0;      // 着陸で跳ねた回数
  double airspeed = 0, ias = 0;   // 真対気速度と指示対気速度 [m/s]
  bool onGround = false, hasFlown = false;
  double trim = 0, brake = 0, stall = 0, te = 0, teRaw = 0, lift = 0, g = 1;
  EngineState engine;
  double time = 0;
  Touchdown touchdown;
  double prevV = 0, distance = 0, maxAgl = 0;
  double aileron = 0, elevator = 0, rudder = 0, wheelSpin = 0;
};

struct ControlInput { double roll = 0, pitch = 0, yaw = 0; };   // -1..1
struct Force { double x = 0, y = 0, z = 0; };   // 外力 [N]（ウインチの索の張力など）

// 地面の標高 [m] を返す関数。UE では Landscape へのライントレース、テストでは解析関数。
using HeightFn = std::function<double(double x, double z)>;

FlightState CreateState(const AircraftParams& a, double x, double y, double z, double heading, bool onGround);
void Launch(FlightState& s, double speed);   // 空中スタート
double TotalMass(const FlightState& s);   // いまの全備重量 [kg]（水バラスト込み）
double TrimAlpha(const AircraftParams& a, double v, double mass = -1);
void StepFlight(FlightState& s, const ControlInput& input, double dt, const Atmosphere& atmo, const HeightFn& height, bool assist,
                const Force* ext = nullptr);
double StallSpeed(const AircraftParams& a, double mass = -1);
double ClampTrim(FlightState& s, double v);

}  // namespace sekiyado
