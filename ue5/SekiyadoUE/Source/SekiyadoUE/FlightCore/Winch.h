// ウインチ曳航：索の張力を外力としてグライダーに与える。JS 版 src/sim/winch.js の移植。
#pragma once
#include "FlightModel.h"
#include <string>

namespace sekiyado {

struct WinchParams {
  double cable = 1100, maxTensionG = 1.3, power = 140000, targetIas = 29;
  double releaseAngle = 68 * 3.14159265358979323846 / 180, hookUp = 0.35;
};
const WinchParams& Winch();

struct WinchState {
  double x = 0, z = 0, y = 0;
  bool attached = true;
  double throttle = 0, tension = 0, angle = 0, reelSpeed = 0, length = 0, time = 0;
  double releaseX = 0, releaseY = 0, releaseZ = 0, releaseTime = -1;
  std::string reason;
};

// 発航点 (x, z) から離陸方向に cable [m] の所にウインチを置く
WinchState CreateWinch(const HeightFn& height, double x, double z);
// 1 ステップ分の張力を out に入れる（自動離脱したら attached = false）
void StepWinch(WinchState& w, const FlightState& s, double dt, Force& out);
bool ReleaseWinch(WinchState& w, const FlightState& s, const std::string& reason);
// 重心フックによる機首上げ傾向と、初心者向けの自動上昇姿勢（スティック前後の入力）
double WinchPitchBias(const WinchState& w, const FlightState& s);
double WinchAssistPitch(const WinchState& w, const FlightState& s);

}  // namespace sekiyado
