# ほかのグライダー（見張りの練習と、上昇気流の目印）。実際の空でも、旋回している機体は上昇気流のありかを教えてくれる。
# 簡単な動き：上昇気流の中では半径 60〜120 m で旋回して、その場の上昇（atmo.lift）から機体の沈下を引いた分だけ昇る。
# 雲底の手前まで昇るか気流が弱まったら、ほかの生きている気流へ滑空して移る。同じ気流の中は皆同じ向きに回る（実際の決まり）。
# 飛行の計算（godot/core）とは別で、自機とはぶつからない。位置は FLARM の画面と地図にも出す。
class_name Traffic
extends Node3D

const V_CLIMB := 24.0    # 旋回中の速度 [m/s]（約 85 km/h）
const V_GLIDE := 31.0    # 移動中の速度 [m/s]（約 110 km/h）
const SINK_CLIMB := 0.8  # 旋回中の機体の沈下 [m/s]
const SINK_GLIDE := 1.1
const FLOOR := 260.0     # これより低くならないように（着陸までは真似しない）

var atmo: Atmo
var height: Callable
var planes := []
var _ph := Atmo.Phase.new()
var _seed := 7
var model: PackedScene


func _rnd() -> float:
	_seed = (_seed * 16807) % 2147483647
	return float(_seed) / 2147483647.0


func build(p_atmo: Atmo, h: Callable, count: int, time: float, quality := 1) -> void:
	atmo = p_atmo
	height = h
	for p in planes:
		(p.node as Node3D).queue_free()
	planes.clear()
	if count <= 0 or atmo.thermals.is_empty():
		return
	if model == null:
		model = load("res://data/models/duo_discus_t%s.glb" % ("" if quality > 0 else "_lod1"))
	var alive := []
	for t in atmo.thermals:
		atmo.phase(t, time, _ph)
		if _ph.env > 0.3 and Vector2(t.x, t.z).length() < 8000.0:
			alive.append(t)
	alive.sort_custom(func(a, b): return Vector2(a.x, a.z).length() < Vector2(b.x, b.z).length())
	for i in count:
		var n: Node3D = model.instantiate()
		add_child(n)
		var p := {"node": n, "x": 0.0, "y": 0.0, "z": 0.0, "heading": _rnd() * TAU, "bank": 0.0, "t": null, "ang": _rnd() * TAU, "climb": true, "vy": 0.0}
		# 最初は生きている気流に 1 機ずつ、自機（滑空場の上）に近い順に配る
		var t: Atmo.Thermal = alive[i % alive.size()] if not alive.is_empty() else atmo.thermals[i % atmo.thermals.size()]
		p.t = t
		var c := _center(t, 500.0)
		p.y = height.call(c.x, c.y) + 350.0 + _rnd() * 600.0
		p.x = c.x + cos(p.ang) * 90.0
		p.z = c.y + sin(p.ang) * 90.0
		planes.append(p)


# 気流の中心（対地高度 agl での風下への傾きと、寿命の中のふらつき込み）
func _center(t: Atmo.Thermal, agl: float) -> Vector2:
	atmo.phase(t, _last_time, _ph)
	return atmo.thermal_center(t, agl) + Vector2(_ph.ox, _ph.oz)


var _last_time := 0.0


# 次に向かう気流：いま生きていて（env が大きい）、近いもの。最初は散らばるように乱数で
func _pick(p: Dictionary, time: float, random := false) -> Atmo.Thermal:
	var best: Atmo.Thermal = null
	var best_s := -1e9
	for t in atmo.thermals:
		if t == p.t:
			continue
		atmo.phase(t, time, _ph)
		if _ph.env < 0.4:
			continue
		var d := Vector2(t.x - p.x, t.z - p.z).length()
		var sc := t.w * _ph.env * 1000.0 - d * 0.4 + (_rnd() * 4000.0 if random else 0.0)
		if d > 9000.0 and not random:
			continue
		if sc > best_s:
			best_s = sc
			best = t
	return best


func update(time: float, dt: float) -> void:
	_last_time = time
	if planes.is_empty() or dt <= 0.0:
		return
	dt = minf(dt, 0.1)
	for p in planes:
		var t: Atmo.Thermal = p.t
		var g: float = height.call(p.x, p.z)
		var agl: float = p.y - g
		atmo.phase(t, time, _ph)
		var c := atmo.thermal_center(t, agl) + Vector2(_ph.ox, _ph.oz)
		var to_c := c - Vector2(p.x, p.z)
		var dir := -1.0 if atmo.thermals.find(t) % 2 == 0 else 1.0   # 気流ごとに回る向きをそろえる
		if p.climb:
			var R := clampf(t.r * 0.42, 60.0, 120.0)
			p.ang += dir * V_CLIMB / R * dt
			var tx: float = c.x + cos(p.ang) * R
			var tz: float = c.y + sin(p.ang) * R
			# 円の上の点へ寄せる（気流が流れても追いかける）
			p.x = lerpf(p.x, tx, minf(1.0, dt * 1.5))
			p.z = lerpf(p.z, tz, minf(1.0, dt * 1.5))
			p.heading = _tangent_heading(p.ang, dir)
			p.bank = lerpf(p.bank, dir * atan(V_CLIMB * V_CLIMB / (9.81 * R)), minf(1.0, dt * 2.0))
			var l := atmo.lift(p.x, p.z, agl, time)
			p.vy = lerpf(p.vy, l - SINK_CLIMB, minf(1.0, dt))
			p.y += p.vy * dt
			if agl > atmo.cloud_base * 0.8 or _ph.env < 0.15 or (l < 0.2 and agl > 400.0):
				var nt := _pick(p, time)
				if nt != null:
					p.t = nt
					p.climb = false
		else:
			var want := atan2(to_c.x, -to_c.y)
			var dh := wrapf(want - p.heading, -PI, PI)
			var turn := clampf(dh, -0.25 * dt, 0.25 * dt)
			p.heading += turn
			p.bank = lerpf(p.bank, clampf(dh * 1.5, -0.5, 0.5), minf(1.0, dt * 2.0))
			p.x += sin(p.heading) * V_GLIDE * dt
			p.z += -cos(p.heading) * V_GLIDE * dt
			p.vy = lerpf(p.vy, -SINK_GLIDE + atmo.lift(p.x, p.z, agl, time), minf(1.0, dt))
			p.y += p.vy * dt
			if to_c.length() < clampf(t.r * 0.42, 60.0, 120.0) * 1.3:
				p.climb = true
				p.ang = atan2(p.z - c.y, p.x - c.x)
			elif _ph.env < 0.1:
				var nt := _pick(p, time)
				if nt != null:
					p.t = nt
		p.y = maxf(p.y, g + FLOOR)
		var n: Node3D = p.node
		n.position = Vector3(p.x, p.y, p.z)
		n.basis = Basis.from_euler(Vector3(0.0 if p.climb else -0.04, -p.heading, -p.bank), EULER_ORDER_YXZ)


# 円の上を角度 ang で回るときの進む向き（方位：北 0、時計回り）。dir = 1 は ang が増える向き（上から見て時計回り）
static func _tangent_heading(ang: float, dir: float) -> float:
	# 位置 (cos a, sin a)（x 東, z 南）。進む向きの速度 = dir * (-sin a, cos a)
	var vx := -sin(ang) * dir
	var vz := cos(ang) * dir
	return atan2(vx, -vz)


# FLARM・地図用：各機の位置
func positions() -> PackedVector3Array:
	var out := PackedVector3Array()
	for p in planes:
		out.append(Vector3(p.x, p.y, p.z))
	return out
