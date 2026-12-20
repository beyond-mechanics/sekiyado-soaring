# 道路を走る車（滑走路のまわり 8 km 四方の国道・県道などの幹線）。低空からの眺めに動きが出て、風向きの目安にはならないが
# 「地面は止まっていない」ことが分かる。場外着陸の練習では、道路は車が走っている（降りる場所ではない）ことも伝わる。
#   - 道路の線は data/roads.json（tools/build_roads.mjs が assets/data/osm.json から作る。© OpenStreetMap contributors）
#   - 左側通行。道路の端まで行くと、つながっている道へ進む（無ければ、地図の端のどこかから入り直す）
#   - 橋の上では桁の高さ（景観の焼き込み src/world/infrastructure.js と同じ式）を走る
#   - 車どうしの追従・信号は無い（上空から見る分には気にならない）。飛行の計算とは無関係
#   - 夕方は前照灯と尾灯が光る
class_name RoadTraffic
extends Node3D

const PATH := "res://data/roads.json"
const STEP := 6.0                                     # 道路の線を細かくする間隔 [m]
const SPEED := [16.5, 9.0, 14.0, 12.0, 10.0]          # 速さ [m/s]：国道（バイパス）・ランプ・主要地方道・県道・市町村道
const DENSITY := [9.0, 2.0, 6.0, 3.5, 1.6]            # 片側 1 km あたりの台数
const LANE_W := 3.2
const COLORS := [0xf2f2f0, 0xf2f2f0, 0xf2f2f0, 0xc8cacc, 0xc8cacc, 0x1c1d20, 0x1c1d20, 0x6c7074, 0x2d4a7a, 0xa02a26, 0xd8d0bc, 0x38506a, 0x7a2f2a, 0x4a6b4f]

var terrain: Terrain
var ways := []          # {pts: PackedVector3Array, s: PackedFloat32Array, len, kind, lanes, a: Vector2i, b: Vector2i}
var ends := {}          # Vector2i(端の座標 ×10) → [[道, 端(0=始点 1=終点)], …]
var sources := []       # 入り口（ほかの道につながっていない端）[[道, 端]]
var cars := []          # {way, dir, s, v, lane, truck, idx}
var mm_car: MultiMesh
var mm_truck: MultiMesh
var material: ShaderMaterial
var _seed := 20261218
var _water: Image = null
var _water_rect := Rect2()


func _rnd() -> float:
	_seed = (_seed * 16807) % 2147483647
	return float(_seed) / 2147483647.0


func setup(t: Terrain, quality: int) -> void:
	terrain = t
	if quality <= 0 or not FileAccess.file_exists(PATH):
		return
	var data = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if not (data is Dictionary):
		return
	_load_water()
	for r in data.roads:
		_add_way(r)
	for i in ways.size():
		for e in 2:
			var key: Vector2i = ways[i].a if e == 0 else ways[i].b
			if not ends.has(key):
				ends[key] = []
			ends[key].append([i, e])
	for key in ends:
		if ends[key].size() == 1:
			sources.append(ends[key][0])
	if ways.is_empty():
		return
	# 台数：道路の種類と長さから。画質「標準」は 6 割
	var k := 0.6 if quality == 1 else 1.0
	for i in ways.size():
		var w: Dictionary = ways[i]
		var n: float = float(w.len) / 1000.0 * DENSITY[w.kind] * 2.0 * k
		var cnt := int(n) + (1 if _rnd() < n - floorf(n) else 0)
		for c in cnt:
			var heavy: bool = _rnd() < (0.16 if w.kind == 0 or w.kind == 2 else 0.05)
			cars.append({"way": i, "dir": 1 if _rnd() < 0.5 else -1, "s": _rnd() * float(w.len), "v": SPEED[w.kind] * (0.85 + 0.3 * _rnd()) * (0.9 if heavy else 1.0),
				"lane": 0, "truck": heavy, "idx": 0})
	material = ShaderMaterial.new()
	material.shader = load("res://shaders/car.gdshader")
	var nc := 0
	var nt := 0
	for c in cars:
		if c.truck:
			c.idx = nt
			nt += 1
		else:
			c.idx = nc
			nc += 1
		c.lane = _pick_lane(c.way)
	mm_car = _multimesh(_car_mesh(), nc)
	mm_truck = _multimesh(_truck_mesh(), nt)
	for c in cars:
		var col := Color.hex((COLORS[int(_rnd() * COLORS.size()) % COLORS.size()] << 8) | 0xff).srgb_to_linear()
		if c.truck:
			# トラックの運転台：白・青・緑・銀が多い
			col = [Color(0.85, 0.85, 0.84), Color(0.10, 0.22, 0.50), Color(0.10, 0.36, 0.22), Color(0.6, 0.62, 0.64), Color(0.85, 0.85, 0.84)][int(_rnd() * 5.0) % 5]
		(mm_truck if c.truck else mm_car).set_instance_color(c.idx, Color.WHITE)
		(mm_truck if c.truck else mm_car).set_instance_custom_data(c.idx, col)
	update(0.0)


func count() -> int:
	return cars.size()


func set_night(night: float, exposure: float) -> void:
	if material:
		material.set_shader_parameter("night", night)
		material.set_shader_parameter("gain", 1.0 / maxf(0.5, exposure))


func _load_water() -> void:
	const DIR := "res://data/scenery/"
	var info = Terrain._json("scenery/instances.json") if FileAccess.file_exists(DIR + "instances.json") else null
	if info is Dictionary and info.has("mask_rect") and ResourceLoader.exists(DIR + "water_mask.png"):
		_water = (load(DIR + "water_mask.png") as Texture2D).get_image()
		if _water.is_compressed():
			_water.decompress()
		var r: Array = info.mask_rect
		_water_rect = Rect2(r[0], r[1], r[2], r[3])


func _in_water(x: float, z: float) -> bool:
	if _water == null or not _water_rect.has_point(Vector2(x, z)):
		return false
	var u := (x - _water_rect.position.x) / _water_rect.size.x
	var v := (z - _water_rect.position.y) / _water_rect.size.y
	return _water.get_pixel(clampi(int(u * _water.get_width()), 0, _water.get_width() - 1), clampi(int(v * _water.get_height()), 0, _water.get_height() - 1)).r > 0.5


func _add_way(r: Dictionary) -> void:
	var p: Array = r.p
	if p.size() < 4:
		return
	# STEP ごとに細かく
	var xz := PackedVector2Array()
	for i in range(0, p.size() - 2, 2):
		var a := Vector2(p[i], p[i + 1])
		var b := Vector2(p[i + 2], p[i + 3])
		var n := maxi(1, ceili(a.distance_to(b) / STEP))
		for k in n:
			xz.append(a.lerp(b, float(k) / n))
	xz.append(Vector2(p[p.size() - 2], p[p.size() - 1]))
	var s := PackedFloat32Array()
	s.append(0.0)
	for i in range(1, xz.size()):
		s.append(s[i - 1] + xz[i].distance_to(xz[i - 1]))
	var L := s[s.size() - 1]
	if L < 4.0:
		return
	var g := PackedFloat32Array()
	for q in xz:
		g.append(terrain.height(q.x, q.y))
	var y := PackedFloat32Array()
	if r.has("b") and L >= 8.0:
		# 橋：桁の上面（src/world/infrastructure.js の buildBridges と同じ式）
		var over := false
		for q in xz:
			if _in_water(q.x, q.y):
				over = true
				break
		if _water == null:
			over = L > 60.0
		var clear := (9.0 if L > 150.0 else (5.0 if L > 40.0 else 2.5)) if over else 4.5
		var g0 := g[0]
		var g1 := g[g.size() - 1]
		for i in xz.size():
			var t := s[i] / L
			var ramp := minf(1.0, minf(s[i], L - s[i]) / 35.0)
			y.append(maxf(g0 + (g1 - g0) * t + 0.4, g[i] + clear * ramp + 0.4))
		for it in 4:
			var y2 := y.duplicate()
			for i in range(1, y.size() - 1):
				y2[i] = (y[i - 1] + y[i] * 2.0 + y[i + 1]) / 4.0
			y = y2
	else:
		for v in g:
			y.append(v + 0.08)
	var pts := PackedVector3Array()
	for i in xz.size():
		pts.append(Vector3(xz[i].x, y[i], xz[i].y))
	var lanes := int(r.get("l", 2))
	ways.append({"pts": pts, "s": s, "len": L, "kind": int(r.k), "lanes": maxi(1, lanes),
		"a": Vector2i(roundi(float(p[0]) * 10.0), roundi(float(p[1]) * 10.0)), "b": Vector2i(roundi(float(p[p.size() - 2]) * 10.0), roundi(float(p[p.size() - 1]) * 10.0))})


func _pick_lane(way: int) -> int:
	var per_dir := maxi(1, int(ways[way].lanes) / 2)
	return int(_rnd() * per_dir) % per_dir


# 端 (way, end) に着いた車の次の道：同じ点につながる道から、なるべくまっすぐ・なるべく太い道を選ぶ
func _next(c: Dictionary) -> void:
	var w: Dictionary = ways[c.way]
	var key: Vector2i = w.b if c.dir > 0 else w.a
	var pts: PackedVector3Array = w.pts
	var n := pts.size()
	var d0 := (pts[n - 1] - pts[n - 2]) if c.dir > 0 else (pts[0] - pts[1])
	var best := -1
	var best_e := 0
	var best_score := -INF
	for e in ends.get(key, []):
		if e[0] == c.way:
			continue
		var w2: Dictionary = ways[e[0]]
		var p2: PackedVector3Array = w2.pts
		var d1 := (p2[1] - p2[0]) if e[1] == 0 else (p2[p2.size() - 2] - p2[p2.size() - 1])
		var straight := Vector2(d0.x, d0.z).normalized().dot(Vector2(d1.x, d1.z).normalized())
		var score := straight * 2.0 - float(w2.kind) * 0.25 + _rnd() * 1.2
		if score > best_score:
			best_score = score
			best = e[0]
			best_e = e[1]
	if best < 0:
		# 行き止まり（地図の端・細い道との交差点）：どこかの入り口から入り直す
		if sources.is_empty():
			c.dir = -c.dir
			c.s = clampf(c.s, 0.0, float(w.len))
			return
		var src: Array = sources[int(_rnd() * sources.size()) % sources.size()]
		best = src[0]
		best_e = src[1]
	c.way = best
	c.dir = 1 if best_e == 0 else -1
	c.s = 0.0 if best_e == 0 else float(ways[best].len)
	c.lane = _pick_lane(best)
	var base: float = SPEED[ways[best].kind] * (0.85 + 0.3 * _rnd())
	c.v = lerpf(c.v, base * (0.9 if c.truck else 1.0), 0.6)


func update(dt: float) -> void:
	if cars.is_empty():
		return
	for c in cars:
		c.s += c.v * c.dir * dt
		var w: Dictionary = ways[c.way]
		if c.s < 0.0 or c.s > float(w.len):
			_next(c)
			w = ways[c.way]
		var s: PackedFloat32Array = w.s
		var pts: PackedVector3Array = w.pts
		# 区間を探す（点は STEP ごとなので、だいたいの位置から前後へ）
		var i := clampi(int(c.s / maxf(0.01, float(w.len)) * (s.size() - 1)), 0, s.size() - 2)
		while i > 0 and s[i] > c.s:
			i -= 1
		while i < s.size() - 2 and s[i + 1] < c.s:
			i += 1
		var seg := maxf(0.001, s[i + 1] - s[i])
		var p := pts[i].lerp(pts[i + 1], clampf((c.s - s[i]) / seg, 0.0, 1.0))
		var fwd := (pts[i + 1] - pts[i]).normalized() * float(c.dir)
		# 左側通行：進む向きの左へ（上から見て x 東・z 南なので、左は (fz, −fx)）
		var left := Vector3(fwd.z, 0.0, -fwd.x).normalized()
		p += left * (LANE_W * 0.5 + LANE_W * float(c.lane))
		var right := Vector3.UP.cross(fwd).normalized()
		var up := fwd.cross(right).normalized()
		var tr := Transform3D(Basis(right, up, fwd), p)
		(mm_truck if c.truck else mm_car).set_instance_transform(c.idx, tr)


func _multimesh(mesh: Mesh, n: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true          # 色は使わない（白）が、Compatibility では custom だけだと頂点色が化けるので両方有効にする
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = n
	# 位置は毎フレーム変わるので、外接箱は 8 km 四方全体にしておく
	mm.custom_aabb = AABB(Vector3(terrain.wxmin, -50.0, terrain.wzmin), Vector3(terrain.wsize, 300.0, terrain.wsize))
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mm


# ---- 形（前が +z。色の a：1 塗装・0.75 そのまま・0.5 前照灯・0.25 尾灯） ----
static func _add_box(st: SurfaceTool, lo: Vector3, hi: Vector3, col: Color, top: Color = Color(-1, 0, 0)) -> void:
	var c := [Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(lo.x, hi.y, lo.z),
		Vector3(lo.x, lo.y, hi.z), Vector3(hi.x, lo.y, hi.z), Vector3(hi.x, hi.y, hi.z), Vector3(lo.x, hi.y, hi.z)]
	# 面と法線（三角形は外から見て時計回りになるよう、下で逆順に並べる）
	var faces := [[[0, 3, 2, 1], Vector3(0, 0, -1)], [[5, 6, 7, 4], Vector3(0, 0, 1)], [[4, 7, 3, 0], Vector3(-1, 0, 0)],
		[[1, 2, 6, 5], Vector3(1, 0, 0)], [[3, 7, 6, 2], Vector3(0, 1, 0)]]
	for f in faces:
		var idx: Array = f[0]
		var colr: Color = top if (f[1] as Vector3).y > 0.5 and top.r >= 0.0 else col
		for k in [0, 2, 1, 0, 3, 2]:
			st.set_normal(f[1])
			st.set_color(colr)
			st.add_vertex(c[idx[k]])


static func _car_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var paint := Color(1, 1, 1, 1.0)
	var glass := Color(0.05, 0.06, 0.07, 0.75)
	var dark := Color(0.03, 0.03, 0.03, 0.75)
	_add_box(st, Vector3(-0.85, 0.28, -2.15), Vector3(0.85, 0.95, 2.15), paint)        # 車体
	_add_box(st, Vector3(-0.76, 0.95, -1.55), Vector3(0.76, 1.45, 0.75), glass, paint) # 客室（窓は暗く、屋根は塗装）
	_add_box(st, Vector3(-0.87, 0.0, -1.75), Vector3(0.87, 0.30, -0.95), dark)        # 後輪
	_add_box(st, Vector3(-0.87, 0.0, 0.95), Vector3(0.87, 0.30, 1.75), dark)          # 前輪
	_add_box(st, Vector3(-0.78, 0.60, 2.15), Vector3(-0.35, 0.82, 2.17), Color(1, 1, 0.9, 0.5))
	_add_box(st, Vector3(0.35, 0.60, 2.15), Vector3(0.78, 0.82, 2.17), Color(1, 1, 0.9, 0.5))
	_add_box(st, Vector3(-0.80, 0.62, -2.17), Vector3(-0.40, 0.84, -2.15), Color(0.6, 0.02, 0.02, 0.25))
	_add_box(st, Vector3(0.40, 0.62, -2.17), Vector3(0.80, 0.84, -2.15), Color(0.6, 0.02, 0.02, 0.25))
	return st.commit()


static func _truck_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var paint := Color(1, 1, 1, 1.0)
	var glass := Color(0.05, 0.06, 0.07, 0.75)
	var dark := Color(0.03, 0.03, 0.03, 0.75)
	var box := Color(0.72, 0.73, 0.74, 0.75)   # アルミの荷台
	_add_box(st, Vector3(-1.15, 0.55, 2.3), Vector3(1.15, 2.55, 4.2), paint)            # 運転台
	_add_box(st, Vector3(-1.10, 1.55, 4.2), Vector3(1.10, 2.35, 4.22), glass)           # 前の窓
	_add_box(st, Vector3(-1.2, 0.85, -4.2), Vector3(1.2, 3.3, 2.15), box)               # 荷台
	_add_box(st, Vector3(-1.2, 0.0, -3.4), Vector3(1.2, 0.85, -1.6), dark)              # 後輪
	_add_box(st, Vector3(-1.2, 0.0, 2.5), Vector3(1.2, 0.55, 3.6), dark)                # 前輪
	_add_box(st, Vector3(-1.05, 0.75, 4.2), Vector3(-0.55, 1.0, 4.22), Color(1, 1, 0.9, 0.5))
	_add_box(st, Vector3(0.55, 0.75, 4.2), Vector3(1.05, 1.0, 4.22), Color(1, 1, 0.9, 0.5))
	_add_box(st, Vector3(-1.1, 0.9, -4.22), Vector3(-0.6, 1.15, -4.2), Color(0.6, 0.02, 0.02, 0.25))
	_add_box(st, Vector3(0.6, 0.9, -4.22), Vector3(1.1, 1.15, -4.2), Color(0.6, 0.02, 0.02, 0.25))
	return st.commit()
