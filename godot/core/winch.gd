# ウインチ曳航。src/sim/winch.js の 1 対 1 移植。
# 滑走路の南端近くのウインチが索を巻き取り、張力を外力としてグライダーの運動方程式に入れる。
class_name Winch
extends RefCounted

const CABLE := 1100.0          # 発航点からウインチまで [m]
const MAX_TENSION_G := 1.3     # 最大張力（機体重量の倍数）
const POWER := 140000.0        # ウインチの出力 [W]
const TARGET_IAS := 29.0       # ウインチマンが狙う速度 [m/s]
const RELEASE_ANGLE := 68.0 * PI / 180.0
const HOOK_UP := 0.35          # 重心フックの高さ（機体基準点から下へ [m]）


class State:
	var x := 0.0
	var z := 0.0
	var y := 0.0
	var attached := true
	var throttle := 0.0
	var tension := 0.0
	var angle := 0.0
	var reel_speed := 0.0
	var length := CABLE
	var time := 0.0
	var release_pos := Vector3.ZERO
	var release_time := -1.0
	var reason := ""


static func create(height: Callable, x: float, z: float) -> State:
	var w := State.new()
	var hx := sin(FlightModel.TAKEOFF_HEADING)
	var hz := -cos(FlightModel.TAKEOFF_HEADING)
	w.x = x + hx * CABLE
	w.z = z + hz * CABLE
	w.y = float(height.call(w.x, w.z)) + 1.2
	return w


static func _smooth(t: float) -> float:
	t = maxf(0.0, minf(1.0, t))
	return t * t * (3.0 - 2.0 * t)


# 1 ステップ分の索の張力 [N] を外力ベクトルで返す。自動離脱したら attached = false
static func step(w: State, s: FlightModel.State, dt: float) -> Vector3:
	if not w.attached:
		return Vector3.ZERO
	w.time += dt
	var hy := s.y - HOOK_UP
	var dx := w.x - s.x
	var dy := w.y - hy
	var dz := w.z - s.z
	var horiz := sqrt(dx * dx + dz * dz)
	var L := sqrt(horiz * horiz + dy * dy)
	var ux := dx / L
	var uy := dy / L
	var uz := dz / L
	w.length = L
	w.angle = atan2(-dy, horiz)
	w.reel_speed = s.vx * ux + s.vy * uy + s.vz * uz
	# 離脱：索の角度が大きい、またはウインチの手前 80 m
	if not s.on_ground and (w.angle > RELEASE_ANGLE or horiz < 80.0):
		release(w, s, "auto")
		return Vector3.ZERO
	var cmd := 1.0
	if s.ias > 15.0:
		cmd = maxf(0.15, minf(1.0, 0.6 + 0.1 * (TARGET_IAS - s.ias)))
	cmd *= 1.0 - 0.75 * _smooth((w.angle - 45.0 * PI / 180.0) / (20.0 * PI / 180.0))
	var rate := 0.6 if w.time < 2.0 else 1.2
	w.throttle += maxf(-rate * dt, minf(rate * dt, cmd - w.throttle))
	var tmax := MAX_TENSION_G * (s.a.mass + s.ballast) * Atmo.G
	var T := w.throttle * minf(tmax, POWER / maxf(1.0, w.reel_speed))
	w.tension = T
	return Vector3(ux * T, uy * T, uz * T)


static func release(w: State, s: FlightModel.State, reason: String) -> bool:
	if w == null or not w.attached:
		return false
	w.attached = false
	w.tension = 0.0
	w.reason = reason
	w.release_pos = Vector3(s.x, s.y - HOOK_UP, s.z)
	w.release_time = w.time
	return true


# 重心フックなので索に引かれると機首が上がろうとする。スティック前後の入力に足す
static func pitch_bias(w: State, s: FlightModel.State) -> float:
	if w == null or not w.attached:
		return 0.0
	var k := w.tension / (MAX_TENSION_G * (s.a.mass + s.ballast) * Atmo.G)
	return k * (0.45 if s.on_ground else 0.08)


# 初心者向けアシスト：浮いたら徐々に上昇姿勢へ。返り値はスティック前後の入力
static func assist_pitch(w: State, s: FlightModel.State) -> float:
	if w == null or not w.attached or s.on_ground:
		return 0.0
	var agl := s.y - w.y
	var target := minf(0.6, 0.1 + agl * 0.012) * (1.0 - _smooth((w.angle - 1.0) / 0.2))
	var p := (target - s.pitch) * 3.0
	if s.ias < 24.0:
		p -= (24.0 - s.ias) * 0.3
	return maxf(-1.0, minf(1.0, p))
