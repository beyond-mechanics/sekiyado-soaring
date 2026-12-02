# 航空機曳航（自動追従アシスト）。src/sim/tow.js の 1 対 1 移植。
# 索の張力は計算せず、曳航機の経路にグライダーを追従させる。
class_name Tow
extends RefCounted

const ROPE := 55.0


class State:
	var x := 0.0
	var z := 0.0
	var y := 0.0
	var v := 0.0
	var heading := 0.0
	var bank := 0.0
	var pitch := 0.0
	var climb := 0.0
	var airborne := false
	var attached := true
	var depart_time := 0.0
	var time := 0.0
	var prop_spin := 0.0


static func create(height: Callable) -> State:
	var t := State.new()
	var h := FlightModel.TAKEOFF_HEADING
	t.x = -sin(h) * 600.0   # 滑走路の手前の端から
	t.z = cos(h) * 600.0
	t.y = float(height.call(t.x, t.z)) + 1.5
	t.heading = h
	return t


static func _angle_diff(a: float, b: float) -> float:
	var d := a - b
	while d > PI:
		d -= 2.0 * PI
	while d < -PI:
		d += 2.0 * PI
	return d


# 1 ステップ。曳航の終わり（対地 600 m）に達したら true
static func step(t: State, s: FlightModel.State, dt: float, height: Callable) -> bool:
	t.time += dt
	t.v = minf(31.0, t.v + (0.6 if t.airborne else 1.15) * dt)
	t.prop_spin += dt * 40.0
	var agl := t.y - float(height.call(t.x, t.z))
	if t.v >= 24.0 and not t.airborne:
		t.airborne = true
	var turn_rate := 0.0
	if t.airborne:
		t.climb = minf(3.2, t.climb + dt * 0.7)
		# 上空 150 m 以降は場周を大きく左旋回しながら上昇
		if agl > 150.0:
			turn_rate = -0.045
		t.heading += turn_rate * dt
		t.y += t.climb * dt
	else:
		t.y = float(height.call(t.x, t.z)) + 1.5
	t.bank += (atan(turn_rate * t.v / 9.81) - t.bank) * minf(1.0, dt * 1.5)
	t.pitch = asin(minf(0.3, t.climb / maxf(t.v, 1.0))) + 0.04
	t.x += sin(t.heading) * t.v * dt
	t.z -= cos(t.heading) * t.v * dt

	# グライダー：曳航機の後方 ROPE m、わずかに上（ハイトウ）。滑らかに追従
	var tx := t.x - sin(t.heading) * ROPE
	var tz := t.z + cos(t.heading) * ROPE
	var ground := float(height.call(tx, tz)) + s.a.gearH
	var ty := maxf(ground, t.y + 2.0 if t.airborne else ground)
	var px := s.x
	var py := s.y
	var pz := s.z
	var k := minf(1.0, dt * 3.5)
	s.x += (tx - s.x) * k
	s.z += (tz - s.z) * k
	s.y += (ty - s.y) * k
	# グライダーは曳航機より先に浮く
	if not t.airborne and t.v > 19.0:
		s.y = maxf(s.y, ground + minf(1.2, (t.v - 19.0) * 0.3))
	s.vx = (s.x - px) / dt
	s.vy = (s.y - py) / dt
	s.vz = (s.z - pz) / dt
	s.heading += _angle_diff(t.heading, s.heading) * k
	s.bank += (t.bank - s.bank) * k
	s.pitch = t.pitch - 0.03
	s.airspeed = t.v
	s.on_ground = s.y <= ground + 0.02
	s.has_flown = (not s.on_ground) or s.has_flown
	s.brake = 0.0
	s.stall = 0.0
	s.g = 1.0
	s.time += dt
	s.wheel_spin += t.v * dt / 0.3
	return s.y - float(height.call(s.x, s.z)) >= 600.0


static func release(t: State, s: FlightModel.State, height: Callable) -> bool:
	if t == null or not t.attached or s.y - float(height.call(s.x, s.z)) < 30.0:
		return false
	t.attached = false
	t.depart_time = 0.0
	s.on_ground = false
	s.has_flown = true
	s.prev_v = s.airspeed
	return true


# 切り離し後：曳航機は左へ降下旋回して離脱
static func step_departure(t: State, dt: float) -> void:
	t.depart_time += dt
	t.heading -= 0.12 * dt
	t.bank += (-0.45 - t.bank) * minf(1.0, dt * 2.0)
	t.pitch += (-0.08 - t.pitch) * minf(1.0, dt)
	t.prop_spin += dt * 40.0
	t.x += sin(t.heading) * t.v * dt
	t.z -= cos(t.heading) * t.v * dt
	t.y -= 4.0 * dt
