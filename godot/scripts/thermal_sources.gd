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


# 上昇気流の一覧（Atmo に渡す {x, z, r, w, period, t0}）。土地被覆が無ければ null（練習用の固定配置）
static func generate(terrain: Terrain, seed: float, count := 34, radius := 11000.0, spacing := 1100.0) -> Variant:
	if terrain.lc_mid == null:
		return null
	var rnd := Rng.new(seed * 7919.0 + 13.0)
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
			var heat := heat_at(terrain, x, z)
			if heat < 0.25:
				continue
			var near := 1.2 - 0.3 * Vector2(x, z).length() / radius
			cands.append({"x": x, "z": z, "heat": heat, "score": heat * near * (0.45 + 0.9 * rnd.next())})
		gz += step
	cands.sort_custom(func(a, b): return a.score > b.score)
	var out := []
	for c in cands:
		if out.size() >= count:
			break
		var close := false
		for t in out:
			if pow(t.x - c.x, 2) + pow(t.z - c.z, 2) < spacing * spacing:
				close = true
				break
		if close:
			continue
		var r: float = (170.0 + 150.0 * rnd.next()) * (0.85 + 0.3 * c.heat)
		var w: float = (1.3 + 2.1 * c.heat) * (0.75 + 0.5 * rnd.next())
		var period := 900.0 + 600.0 * rnd.next()
		out.append({"x": c.x, "z": c.z, "r": r, "w": w, "period": period, "t0": rnd.next() * period, "heat": c.heat})
	return out
