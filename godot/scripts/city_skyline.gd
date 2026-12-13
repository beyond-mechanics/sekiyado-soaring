# 都心・大宮・横浜などの街並みと、関東一円の高い建物・駅舎（OpenStreetMap の形と高さ、data/kanto/skyline.bin）。
# 地理院のベクトルタイルの建物（gsi_buildings.gd、近く 1〜3 km だけ・高さは推定）より遠くまで、実際の高さで描くので、
# 関宿の上空からも地平線に新宿・池袋・大宮・幕張などのビル群が見える。
#   - 低め（45 m 未満）：画質に応じて 4〜14 km まで
#   - 高層（45 m 以上）：20〜70 km まで（地球の丸みで沈むのは地面の高さ terrain.height に入っている）
#   - 東京スカイツリー・東京タワーは形を作って置く（OSM の同じ場所の塔は使わない）
# 同じ建物を地理院のタイルからも作らないよう、gsi_buildings.gd は covers() で重なりを確かめて飛ばす。
# 取得：tools/fetch_skyline.py（Actions fetch-skyline.yml）。出典：© OpenStreetMap contributors（ODbL 1.0）
class_name CitySkyline
extends Node3D

const PATH := "res://data/kanto/skyline.bin"
const CELL := 2000.0        # メッシュの区画 [m]
const GRID := 200.0         # covers() の索引の区画 [m]
const TALL := 45.0
const FLOOR := 3.4

# 名所（緯度・経度）。OSM の同じ場所の塔・建物は使わない
const SKYTREE := Vector2(35.710063, 139.810700)
const TOKYO_TOWER := Vector2(35.658581, 139.745433)

const WALL_OFFICE := [0x9aa3aa, 0xb9bcb8, 0xc8c3b6, 0x8c949b, 0xa9b3b8, 0xd2d0c8, 0x7f8a92, 0xb0a998, 0x9da6a0]
const WALL_GLASS := [0x6f8291, 0x7d8e9c, 0x5e6f7e, 0x8a9aa6, 0x93a0a8, 0x6a7680]
const ROOF := [0x8e8f8c, 0x7c7e7d, 0x9a9890, 0x6f7275, 0xa3a39d]

var terrain: Terrain = null
var material: Material = null
var plain: StandardMaterial3D = null
var quality := 2
var exclude := Rect2()
var count := 0
var loaded := false
var polys: Array[PackedVector2Array] = []   # 輪郭（ローカル座標、正の向き）
var heights := PackedFloat32Array()
var kinds := PackedByteArray()
var index := {}             # Vector2i(200 m 区画) → PackedInt32Array
var _task := -1
var _result := []
var _landmark_xz: Array[Vector2] = []


static func geo_to_local(lat: float, lon: float) -> Vector2:
	var m_lon := 111320.0 * cos(deg_to_rad(PhotoStream.LAT0))
	return Vector2((lon - PhotoStream.LON0) * m_lon, -(lat - PhotoStream.LAT0) * PhotoStream.M_LAT)


func setup(t: Terrain, mat: Material, q: int) -> void:
	terrain = t
	material = mat
	quality = q
	exclude = Rect2(t.wxmin, t.wzmin, t.wsize, t.wsize)
	plain = StandardMaterial3D.new()
	plain.vertex_color_use_as_albedo = true
	plain.roughness = 0.7
	_landmark_xz = [geo_to_local(SKYTREE.x, SKYTREE.y), geo_to_local(TOKYO_TOWER.x, TOKYO_TOWER.y)]
	if not FileAccess.file_exists(PATH):
		return
	_load()
	# 形を作るのは裏のスレッドで（数万棟）
	_task = WorkerThreadPool.add_task(_build_all)
	_add_landmarks()


# 景観の焼き込み（Electron 版の src/world/infrastructure.js）にある簡単なスカイツリーを隠す（位置も約 170 m ずれている）
func hide_baked(root: Node) -> void:
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or not mi.is_inside_tree():
			continue
		var a := mi.global_transform * mi.get_aabb()
		var c := Vector2(a.get_center().x, a.get_center().z)
		if c.distance_to(_landmark_xz[0]) < 400.0 and a.end.y > 200.0 and a.size.x < 120.0:
			mi.visible = false


func _load() -> void:
	var b := FileAccess.get_file_as_bytes(PATH)
	if b.size() < 8 or b.slice(0, 4).get_string_from_ascii() != "SKY1":
		return
	var n := b.decode_u32(4)
	var o := 8
	for i in n:
		var h := b.decode_float(o)
		var kind := b[o + 4]
		var nv := b.decode_u16(o + 6)
		o += 8
		var p := PackedVector2Array()
		p.resize(nv)
		var cx := 0.0
		var cz := 0.0
		for k in nv:
			var q := Vector2(b.decode_float(o), b.decode_float(o + 4))
			p[k] = q
			cx += q.x
			cz += q.y
			o += 8
		var c := Vector2(cx, cz) / maxf(1.0, nv)
		if exclude.grow(200.0).has_point(c) or _near_landmark(c, 160.0):
			continue
		if GsiBuildings._area(p) < 0.0:
			p.reverse()
		var idx := polys.size()
		polys.append(p)
		heights.append(h)
		kinds.append(kind)
		# 索引（外接長方形が掛かる 200 m 区画すべて）
		var r := Rect2(p[0], Vector2.ZERO)
		for q in p:
			r = r.expand(q)
		for gz in range(floori(r.position.y / GRID), floori(r.end.y / GRID) + 1):
			for gx in range(floori(r.position.x / GRID), floori(r.end.x / GRID) + 1):
				var key := Vector2i(gx, gz)
				if not index.has(key):
					index[key] = PackedInt32Array()
				var arr: PackedInt32Array = index[key]
				arr.append(idx)
				index[key] = arr
	count = polys.size()
	loaded = true


func _near_landmark(c: Vector2, r: float) -> bool:
	for l in _landmark_xz:
		if c.distance_to(l) < r:
			return true
	return false


# 地理院の建物（中心 x, z）がこの建物群のどれかの輪郭の中にあるか。裏のスレッドから呼ばれる（読むだけ）
func covers(x: float, z: float) -> bool:
	if not loaded:
		return false
	var p := Vector2(x, z)
	if _near_landmark(p, 120.0):
		return true
	var key := Vector2i(floori(x / GRID), floori(z / GRID))
	if not index.has(key):
		return false
	for i in index[key]:
		if Geometry2D.is_point_in_polygon(p, polys[i]):
			return true
	return false


func _process(_dt: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_attach()


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


# ---- 形を作る（裏のスレッド） ----
func _build_all() -> void:
	var cells := {}   # Vector3i(cx, cz, tall) → [V, N, C, U, center]
	for i in polys.size():
		var p := polys[i]
		var c := Vector2.ZERO
		for q in p:
			c += q
		c /= p.size()
		var h := heights[i]
		var key := Vector3i(floori(c.x / CELL), floori(c.y / CELL), 1 if h >= TALL else 0)
		if not cells.has(key):
			var cc := Vector3((key.x + 0.5) * CELL, 0.0, (key.y + 0.5) * CELL)
			cells[key] = [PackedVector3Array(), PackedVector3Array(), PackedColorArray(), PackedVector2Array(), cc]
		var e: Array = cells[key]
		_one(p, h, kinds[i], c, e)
	var out := []
	for key in cells:
		var e: Array = cells[key]
		if (e[0] as PackedVector3Array).is_empty():
			continue
		out.append([key, e[0], e[1], e[2], e[3], e[4]])
	_result = out


func _one(loc: PackedVector2Array, h: float, kind: int, c: Vector2, e: Array) -> void:
	var V: PackedVector3Array = e[0]
	var N: PackedVector3Array = e[1]
	var C: PackedColorArray = e[2]
	var U: PackedVector2Array = e[3]
	var o: Vector3 = e[4]
	var gmin := INF
	for q in loc:
		gmin = minf(gmin, terrain.height(q.x, q.y))
	if is_nan(gmin) or gmin == INF:
		return
	var hs := GsiBuildings._hash(int(c.x * 3.0) * 73856093 ^ int(c.y * 3.0) * 19349663)
	var y0 := gmin - 0.5 - o.y
	var top := gmin + h - o.y
	var n := loc.size()
	var area := absf(GsiBuildings._area(loc))
	# 塔（鉄塔・電波塔）：細くすぼまる柱
	if kind == 2:
		var col := GsiBuildings._hex(0xb8b4ac, 0.6)
		var sc := 0.25
		for i in n:
			var a := loc[i] - Vector2(o.x, o.z)
			var b := loc[(i + 1) % n] - Vector2(o.x, o.z)
			var cl := c - Vector2(o.x, o.z)
			var at := cl + (a - cl) * sc
			var bt := cl + (b - cl) * sc
			var nn := Vector3(b.y - a.y, 0.4, -(b.x - a.x)).normalized()
			GsiBuildings._quad(V, N, C, U, Vector3(a.x, y0, a.y), Vector3(b.x, y0, b.y), Vector3(bt.x, top, bt.y), Vector3(at.x, top, at.y), nn, col)
		return
	var glass := h >= 80.0 and hs < 0.7
	var wl: Array = WALL_GLASS if glass else WALL_OFFICE
	var wc := GsiBuildings._hex(wl[int(hs * 997.0) % wl.size()], 0.72 if glass else 0.78)
	if kind == 1:
		wc = GsiBuildings._hex(0xc4c0b6, 0.75)
	var along := 0.0
	# 窓：低い建物は 1 階 3.4 m、高層はガラスの帯を細かく（窓のテクスチャを縦に詰める）
	var vstep := FLOOR if not glass else 2.4
	for i in n:
		var a := loc[i] - Vector2(o.x, o.z)
		var b := loc[(i + 1) % n] - Vector2(o.x, o.z)
		var L := a.distance_to(b)
		var nn := Vector3(b.y - a.y, 0.0, -(b.x - a.x)).normalized()
		var u0 := along / 3.6
		var u1 := (along + L) / 3.6
		var vt := (top - y0 - 0.5) / vstep
		var uvs := [Vector2(u0, 0.04), Vector2(u1, 0.04), Vector2(u1, vt), Vector2(u0, vt)]
		GsiBuildings._quad(V, N, C, U, Vector3(a.x, y0, a.y), Vector3(b.x, y0, b.y), Vector3(b.x, top, b.y), Vector3(a.x, top, a.y), nn, wc, uvs)
		along += L
	# 陸屋根＋パラペット
	var rc := GsiBuildings._hex(ROOF[int(hs * 311.0) % ROOF.size()], 0.5)
	var tri := Geometry2D.triangulate_polygon(loc)
	var ytop := top + 0.6
	for i in range(0, tri.size(), 3):
		var p0 := loc[tri[i]] - Vector2(o.x, o.z)
		var p1 := loc[tri[i + 1]] - Vector2(o.x, o.z)
		var p2 := loc[tri[i + 2]] - Vector2(o.x, o.z)
		GsiBuildings._tri(V, N, C, U, Vector3(p0.x, ytop, p0.y), Vector3(p1.x, ytop, p1.y), Vector3(p2.x, ytop, p2.y), Vector3.UP, rc)
	for i in n:
		var a := loc[i] - Vector2(o.x, o.z)
		var b := loc[(i + 1) % n] - Vector2(o.x, o.z)
		var nn := Vector3(b.y - a.y, 0.0, -(b.x - a.x)).normalized()
		GsiBuildings._quad(V, N, C, U, Vector3(a.x, top, a.y), Vector3(b.x, top, b.y), Vector3(b.x, ytop, b.y), Vector3(a.x, ytop, a.y), nn, wc)
	# 屋上の塔屋（機械室・ヘリポートの台）：外接長方形の真ん中に小さな箱
	if h >= 30.0 and area > 300.0:
		var r := GsiBuildings._min_rect(loc)
		if r.size() > 0:
			var k := 0.35 + 0.2 * hs
			var hl: float = float(r.hl) * k
			var hw: float = float(r.hw) * k
			var ux: float = r.ux
			var uz: float = r.uz
			var cx: float = float(r.cx) - o.x
			var cz: float = float(r.cz) - o.z
			var ph := 3.0 + 4.0 * hs + (h * 0.03 if h > 100.0 else 0.0)
			var corners: Array[Vector2] = []
			for s in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
				corners.append(Vector2(cx + ux * hl * s.x - uz * hw * s.y, cz + uz * hl * s.x + ux * hw * s.y))
			if GsiBuildings._area(PackedVector2Array(corners)) < 0.0:
				corners.reverse()
			var pc := wc * 0.9
			for i in 4:
				var a := corners[i]
				var b := corners[(i + 1) % 4]
				var nn := Vector3(b.y - a.y, 0.0, -(b.x - a.x)).normalized()
				GsiBuildings._quad(V, N, C, U, Vector3(a.x, ytop, a.y), Vector3(b.x, ytop, b.y), Vector3(b.x, ytop + ph, b.y), Vector3(a.x, ytop + ph, a.y), nn, pc)
			GsiBuildings._tri(V, N, C, U, Vector3(corners[0].x, ytop + ph, corners[0].y), Vector3(corners[1].x, ytop + ph, corners[1].y), Vector3(corners[2].x, ytop + ph, corners[2].y), Vector3.UP, rc)
			GsiBuildings._tri(V, N, C, U, Vector3(corners[0].x, ytop + ph, corners[0].y), Vector3(corners[2].x, ytop + ph, corners[2].y), Vector3(corners[3].x, ytop + ph, corners[3].y), Vector3.UP, rc)


func _attach() -> void:
	var near_end: float = [4000.0, 7000.0, 10000.0, 14000.0][quality]
	var far_end: float = [20000.0, 35000.0, 50000.0, 70000.0][quality]
	for e in _result:
		var key: Vector3i = e[0]
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = e[1]
		arr[Mesh.ARRAY_NORMAL] = e[2]
		arr[Mesh.ARRAY_COLOR] = e[3]
		arr[Mesh.ARRAY_TEX_UV] = e[4]
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		mesh.surface_set_material(0, material)
		var mi := MeshInstance3D.new()
		mi.name = "街_%d_%d_%s" % [key.x, key.y, "高" if key.z == 1 else "低"]
		mi.mesh = mesh
		mi.position = e[5]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = far_end if key.z == 1 else near_end
		mi.visibility_range_end_margin = 500.0
		add_child(mi)
	_result = []


# ---- 名所：東京スカイツリー（634 m）・東京タワー（333 m） ----
# 断面の輪（高さ y、半径 r、色、角数 k：3 は三角形、それ以上は円に近い）を下から順に並べ、隣どうしを面でつなぐ
func _add_landmarks() -> void:
	var white := Color(0.80, 0.83, 0.86).srgb_to_linear()
	var deck := Color(0.30, 0.34, 0.40).srgb_to_linear()
	var steel := Color(0.62, 0.64, 0.66).srgb_to_linear()
	# スカイツリー：足元は一辺約 68 m の三角形、上へ行くほど円く細く。展望デッキ（350 m）・展望回廊（450 m）・ゲイン塔
	var st := [
		[0.0, 20.0, white, 0.0], [60.0, 18.0, white, 0.15], [150.0, 16.5, white, 0.45], [250.0, 15.0, white, 0.8],
		[330.0, 14.0, white, 1.0], [332.0, 21.0, deck, 1.0], [342.0, 22.0, deck, 1.0], [352.0, 22.0, deck, 1.0], [356.0, 18.0, white, 1.0],
		[360.0, 12.5, white, 1.0], [440.0, 11.5, white, 1.0], [442.0, 15.5, deck, 1.0], [452.0, 15.5, deck, 1.0], [455.0, 10.0, white, 1.0],
		[495.0, 8.0, white, 1.0], [497.0, 4.0, steel, 1.0], [600.0, 2.8, steel, 1.0], [634.0, 1.0, steel, 1.0], [634.0, 0.0, steel, 1.0],
	]
	_lathe("東京スカイツリー", _landmark_xz[0], st, 3, 24, 0.0)
	# 東京タワー：四角い鉄塔（赤（インターナショナルオレンジ）と白の帯）、大展望台 150 m・特別展望台 250 m
	var org := Color(0.86, 0.33, 0.12).srgb_to_linear()
	var wht := Color(0.86, 0.86, 0.84).srgb_to_linear()
	var glass := Color(0.32, 0.36, 0.40).srgb_to_linear()
	var tt := [
		[0.0, 56.0, org, 1.0], [40.0, 34.0, org, 0.0], [80.0, 20.0, wht, 0.0], [120.0, 13.5, org, 0.0], [140.0, 11.5, org, 0.0],
		[141.0, 17.0, glass, 0.0], [158.0, 17.0, glass, 0.0], [159.0, 10.0, wht, 0.0], [190.0, 7.6, org, 0.0], [221.0, 6.0, wht, 0.0],
		[222.0, 8.5, glass, 0.0], [230.0, 8.5, glass, 0.0], [231.0, 5.2, org, 0.0], [252.0, 3.8, wht, 0.0], [275.0, 3.0, org, 0.0],
		[300.0, 2.2, wht, 0.0], [333.0, 0.8, org, 0.0], [333.0, 0.0, org, 0.0],
	]
	_lathe("東京タワー", _landmark_xz[1], tt, 4, 4, PI / 4.0)


func _lathe(nm: String, xz: Vector2, rings: Array, base_k: int, seg: int, rot: float) -> void:
	var g := terrain.height(xz.x, xz.y)
	if is_nan(g):
		return
	var V := PackedVector3Array()
	var N := PackedVector3Array()
	var C := PackedColorArray()
	var pts := []   # 輪ごとの点
	for r in rings:
		var ring := PackedVector3Array()
		for i in seg:
			var ang := rot + TAU * i / seg
			var d := Vector2(cos(ang), sin(ang))
			# 角の数 base_k の正多角形（の外接円半径 r）と円を mix で混ぜる
			# 角の数 base_k の正多角形（内接円の半径 r）と半径 r の円を mix で混ぜる
			var poly_r := 1.0
			if base_k >= 3 and seg > base_k:
				var sector := TAU / base_k
				poly_r = 1.0 / cos(fposmod(ang - rot, sector) - sector / 2.0)
			var rr: float = float(r[1]) * lerpf(poly_r, 1.0, float(r[3]))
			ring.append(Vector3(d.x * rr, float(r[0]), d.y * rr))
		pts.append(ring)
	for j in rings.size() - 1:
		var A: PackedVector3Array = pts[j]
		var B: PackedVector3Array = pts[j + 1]
		var col: Color = rings[j + 1][2] if float(rings[j + 1][0]) > float(rings[j][0]) + 0.01 else rings[j][2]
		var dy: float = float(rings[j + 1][0]) - float(rings[j][0])
		var dr: float = float(rings[j + 1][1]) - float(rings[j][1])
		for i in seg:
			var a := A[i]
			var b := A[(i + 1) % seg]
			var c := B[(i + 1) % seg]
			var d := B[i]
			var mid := (a + b) * 0.5
			var radial := Vector3(mid.x, 0.0, mid.z).normalized()
			var ref := (radial * dy + Vector3.UP * -dr).normalized()
			_face(V, N, C, a, b, c, ref, col)
			_face(V, N, C, a, c, d, ref, col)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = V
	arr[Mesh.ARRAY_NORMAL] = N
	arr[Mesh.ARRAY_COLOR] = C
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, plain)
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = mesh
	mi.position = Vector3(xz.x, g - 1.0, xz.y)
	mi.visibility_range_end = 120000.0
	add_child(mi)


# 三角形 1 枚（ref の側が表。試した結果、この並べ方で表になる）。面の法線は ref に合わせる（側面は丸みのある陰影に）
static func _face(V: PackedVector3Array, N: PackedVector3Array, C: PackedColorArray, a: Vector3, b: Vector3, c: Vector3, ref: Vector3, col: Color) -> void:
	var cr := (b - a).cross(c - a)
	if cr.length_squared() < 1e-8:
		return
	var n := cr.normalized()
	if n.dot(ref) < 0.0:
		var t := b
		b = c
		c = t
		n = -n
	for p in [a, b, c]:
		V.append(p)
		N.append(n)
		C.append(col)
