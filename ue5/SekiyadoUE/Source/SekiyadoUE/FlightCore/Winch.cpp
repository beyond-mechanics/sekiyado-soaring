#include "Winch.h"
#include "FlightMath.h"
#include <cmath>

namespace sekiyado {

const WinchParams& Winch() { static const WinchParams p; return p; }

WinchState CreateWinch(const HeightFn& height, double x, double z) {
  const WinchParams& P = Winch();
  const double hx = std::sin(kTakeoffHeading), hz = -std::cos(kTakeoffHeading);
  WinchState w;
  w.x = x + hx * P.cable; w.z = z + hz * P.cable; w.y = height(w.x, w.z) + 1.2; w.length = P.cable;
  return w;
}

void StepWinch(WinchState& w, const FlightState& s, double dt, Force& out) {
  const WinchParams& P = Winch();
  out = Force();
  if (!w.attached) return;
  w.time += dt;
  const double hy = s.y - P.hookUp;
  const double dx = w.x - s.x, dy = w.y - hy, dz = w.z - s.z;
  const double horiz = std::hypot(dx, dz), L = std::hypot(horiz, dy);
  const double ux = dx / L, uy = dy / L, uz = dz / L;
  w.length = L;
  w.angle = std::atan2(-dy, horiz);
  w.reelSpeed = s.vx * ux + s.vy * uy + s.vz * uz;
  if (!s.onGround && (w.angle > P.releaseAngle || horiz < 80)) { ReleaseWinch(w, s, "auto"); return; }
  double cmd = 1;
  if (s.ias > 15) cmd = Max(0.15, Min(1, 0.6 + 0.1 * (P.targetIas - s.ias)));
  cmd *= 1 - 0.75 * Smooth((w.angle - 45 * kPi / 180) / (20 * kPi / 180));
  const double rate = w.time < 2 ? 0.6 : 1.2;
  w.throttle += Max(-rate * dt, Min(rate * dt, cmd - w.throttle));
  const double Tmax = P.maxTensionG * (s.a->mass + s.ballast) * kG;
  const double T = w.throttle * Min(Tmax, P.power / Max(1, w.reelSpeed));
  w.tension = T;
  out.x = ux * T; out.y = uy * T; out.z = uz * T;
}

bool ReleaseWinch(WinchState& w, const FlightState& s, const std::string& reason) {
  if (!w.attached) return false;
  w.attached = false; w.tension = 0; w.reason = reason;
  w.releaseX = s.x; w.releaseY = s.y - Winch().hookUp; w.releaseZ = s.z; w.releaseTime = w.time;
  return true;
}

double WinchPitchBias(const WinchState& w, const FlightState& s) {
  if (!w.attached) return 0;
  const double k = w.tension / (Winch().maxTensionG * (s.a->mass + s.ballast) * kG);
  return k * (s.onGround ? 0.45 : 0.08);
}

double WinchAssistPitch(const WinchState& w, const FlightState& s) {
  if (!w.attached || s.onGround) return 0;
  const double agl = s.y - w.y;
  const double target = Min(0.6, 0.1 + agl * 0.012) * (1 - Smooth((w.angle - 1.0) / 0.2));
  double p = (target - s.pitch) * 3;
  if (s.ias < 24) p -= (24 - s.ias) * 0.3;
  return Clamp(p, -1, 1);
}

}  // namespace sekiyado
