# 土地被覆（ESA WorldCover）から上昇気流の発生源を選ぶ。src/world/thermalSources.js の移植。
# 日射で温まりやすい所（市街地・裸地・乾いた畑）ほど出やすく、川・湖・湿地からは出にくい。
class_name ThermalSources
extends RefCounted

const HEAT := {10: 0.4, 20: 0.6, 30: 0.7, 40: 0.9, 50: 1.0, 60: 1.0, 70: 0.0, 80: 0.0, 90: 0.1, 95: 0.05, 100: 0.5}


class Rng:
	var s := 1
	func _init(seed: float) -> void:
		s = (int(floorf(seed)) % 2147483646) + 1
	func next() -> float:
		s = (s * 16807) % 2147483647
		return float(s) / 2147483647.0


# 地点のまわり（約 400 m 四方）の平均の温まりやすさ。水面の割合が多いと強く減らす
static func heat_at(terrain: Terrain, x: float, z: float) -> float:
	var sum := 0.0
	var water := 0
	var n := 0
	for dj in range(-3, 4):
		for di in range(-3, 4):
			var c := terrain.landcover_class(x + di * 60.0, z + dj * 60.0)
			if c < 0:
				continue
			sum += HEAT.get(c, 0.5)
			if c == 80 or c == 90:
				water += 1
			n += 1
	if n == 0:
		return 0.0
	return (sum / n) * (1.0 - 0.6 * water / n)


# クラウドストリートの並び方（thermalSources.js の streetParams）：k＝並びの強さ（0〜1）、(cx, cz)＝列に直角な向き、
# gap＝列の間隔 [m]（雲底の約 2.7 倍）、offset＝列の位置のずれ
static func street_params(wind_speed: float, wind_from_deg: float, cloud_base: float, r01: float) -> Dictionary:
	var u := clampf((wind_speed - 4.0) / 4.0, 0.0, 1.0)
	var to := (wind_from_deg + 180.0 + 10.0) * PI / 180.0   # 吹いていく向き（雲底の半分の高さ）
	var gap := 2.7 * cloud_base
	return {"k": u * u * (3.0 - 2.0 * u), "cx": cos(to), "cz": sin(to), "gap": gap, "offset": r01 * gap}


# 上昇気流の一覧（Atmo に渡す {x, z, r, w, period, t0}）。土地被覆が無ければ null（練習用の固定配置）。
# 風が強い日（地表で 4 m/s を超えるあたりから、8 m/s でいっぱい）は、風に沿った列（クラウドストリート）に並ぶ
static func generate(terrain: Terrain, seed: float, wind_speed := 0.0, wind_from_deg := 0.0, cloud_base := 1300.0,
		count := 34, radius := 11000.0, spacing := 1100.0) -> Variant:
	if terrain.lc_mid == null:
		return null
	var rnd := Rng.new(seed * 7919.0 + 13.0)
	var street := street_params(wind_speed, wind_from_deg, cloud_base, rnd.next())
	var sk: float = street.k
	var cands := []
	var step := 600.0
	var gz := -radius
	while gz <= radius:
		var gx := -radius
		while gx <= radius:
			var x := gx + (rnd.next() - 0.5) * step
			var z := gz + (rnd.next() - 0.5) * step
			gx += step
			if Vector2(x, z).length() > radius:
				continue
			# 列からの横のずれ d を求め、列へ引き寄せる。列の近くほど選ばれやすい
			var gain := 1.0
			if sk > 0.0:
				var c: float = x * street.cx + z * street.cz + street.offset
				var d: float = c - roundf(c / street.gap) * street.gap
				x -= street.cx * d * 0.7 * sk
				z -= street.cz * d * 0.7 * sk
				gain = 1.0 + sk * (2.2 * exp(-pow(d / (0.14 * street.gap), 2.0)) - 0.6)
			var heat := heat_at(terrain, x, z)
			if heat < 0.25:
				continue
			var near := 1.2 - 0.3 * Vector2(x, z).length() / radius
			cands.append({"x": x, "z": z, "heat": heat, "score": heat * near * gain * (0.45 + 0.9 * rnd.next())})
		gz += step
	cands.sort_custom(func(a, b): return a.score > b.score)
	var out := []
	var sp := spacing * (1.0 - 0.3 * sk)
	for c in cands:
		if out.size() >= count:
			break
		var close := false
		for t in out:
			if pow(t.x - c.x, 2) + pow(t.z - c.z, 2) < sp * sp:
				close = true
				break
		if close:
			continue
		var r: float = (170.0 + 150.0 * rnd.next()) * (0.85 + 0.3 * c.heat)
		var w: float = (1.3 + 2.1 * c.heat) * (0.75 + 0.5 * rnd.next())
		var period := 900.0 + 600.0 * rnd.next()
		out.append({"x": c.x, "z": c.z, "r": r, "w": w, "period": period, "t0": rnd.next() * period, "heat": c.heat})
	return out
