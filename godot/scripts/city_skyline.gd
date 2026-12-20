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

const WALL_OFFICE := [0xc9ccca, 0xd6d3c8, 0xb8bec2, 0xe0ded6, 0xc2c7c4, 0xd9cdb8, 0xaab2b8, 0xcfc8ba, 0xb5b0a6, 0xe6e3dc, 0xbfb4a4]
const WALL_GLASS := [0x6f8291, 0x7d8e9c, 0x5e6f7e, 0x8a9aa6, 0x93a0a8, 0x6a7680]
const WALL_RESID := [0xe4dfd2, 0xd8d0c0, 0xcfc4b0, 0xc4ad94, 0xa88a74, 0xe9e6de, 0xc9c6bd, 0xddd3c2, 0xb9aa98, 0xd9c7b0, 0x9c7f6a]
const ROOF := [0x8e8f8c, 0x7c7e7d, 0x9a9890, 0x6f7275, 0xa3a39d]
const ROOF_RESID := [0x8e8f8c, 0x6f8a78, 0x7c7e7d, 0x7a9484, 0x9a9890, 0x8a7468]   # 緑の防水塗装の屋上も多い

var terrain: Terrain = null
var material: Material = null
var beacon_material: ShaderMaterial = null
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


func setup(t: Terrain, q: int) -> void:
	terrain = t
	var sm := ShaderMaterial.new()
	sm.shader = load("res://shaders/city.gdshader")
	material = sm
	beacon_material = ShaderMaterial.new()
	beacon_material.shader = load("res://shaders/city_beacon.gdshader")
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
# 区画ごとの配列：[V, N, C, U, 中心, U2, 障害灯 V, 障害灯 U, 障害灯 C]
func _build_all() -> void:
	var cells := {}   # Vector3i(cx, cz, tall) → 配列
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
			cells[key] = [PackedVector3Array(), PackedVector3Array(), PackedColorArray(), PackedVector2Array(), cc,
				PackedVector2Array(), PackedVector3Array(), PackedVector2Array(), PackedColorArray()]
		var e: Array = cells[key]
		_one(p, h, kinds[i], c, e)
	var out := []
	for key in cells:
		var e: Array = cells[key]
		if (e[0] as PackedVector3Array).is_empty():
			continue
		out.append([key, e])
	_result = out


# 壁の種類（shaders/city.gdshader の UV2.y）
const ST_OFFICE := 0
const ST_GLASS := 1
const ST_RESID := 2
const ST_STRIP := 3
const ST_BLANK := 4
const ST_HELI := 8


# 四角形 1 枚（壁・箱の面）。UV2 ＝（建物の乱数, 壁の種類）
static func _q(e: Array, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color, uvs: Array, bh: float, style: int) -> void:
	GsiBuildings._quad(e[0], e[1], e[2], e[3], a, b, c, d, n, col, uvs)
	var u2: PackedVector2Array = e[5]
	var v := Vector2(bh, style)
	for k in 6:
		u2.append(v)


static func _t(e: Array, a: Vector3, b: Vector3, c: Vector3, n: Vector3, col: Color, bh: float, style: int, uvs: Array = []) -> void:
	GsiBuildings._tri(e[0], e[1], e[2], e[3], a, b, c, n, col)
	var u2: PackedVector2Array = e[5]
	var v := Vector2(bh, style)
	for k in 3:
		u2.append(v)
	if uvs.size() == 3:
		var U: PackedVector2Array = e[3]
		var m := U.size()
		for k in 3:
			U[m - 3 + k] = uvs[k]


# 角柱（輪郭 loc は区画の中心からの座標、正の向き）：壁（ya〜yb）と、roof なら上面＋パラペット。
# v0 は壁の下端の「足元からの高さ」[m]（窓の段がセットバックの上下でそろう）
func _prism(e: Array, loc: PackedVector2Array, ya: float, yb: float, v0: float, wc: Color, style: int, bh: float, rc: Color, roof: bool) -> void:
	var n := loc.size()
	var along := bh * 37.0
	for i in n:
		var a := loc[i]
		var b := loc[(i + 1) % n]
		var L := a.distance_to(b)
		var nn := Vector3(b.y - a.y, 0.0, -(b.x - a.x)).normalized()
		var uvs := [Vector2(along, v0), Vector2(along + L, v0), Vector2(along + L, v0 + yb - ya), Vector2(along, v0 + yb - ya)]
		_q(e, Vector3(a.x, ya, a.y), Vector3(b.x, ya, b.y), Vector3(b.x, yb, b.y), Vector3(a.x, yb, a.y), nn, wc, uvs, bh, style)
		along += L
	if not roof:
		return
	var tri := Geometry2D.triangulate_polygon(loc)
	var yr := yb - 0.9   # 屋上の床はパラペットの上端より少し下
	for i in range(0, tri.size(), 3):
		var p0 := loc[tri[i]]
		var p1 := loc[tri[i + 1]]
		var p2 := loc[tri[i + 2]]
		_t(e, Vector3(p0.x, yr, p0.y), Vector3(p1.x, yr, p1.y), Vector3(p2.x, yr, p2.y), Vector3.UP, rc, bh, ST_BLANK)


# 輪郭を中心 c のまわりに k 倍に縮める（セットバック）
static func _shrink(loc: PackedVector2Array, c: Vector2, k: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q in loc:
		out.append(c + (q - c) * k)
	return out


# 箱（中心 cx, cz、長辺の向き ux, uz、半分の長さ hl・幅 hw）
func _box(e: Array, cx: float, cz: float, ux: float, uz: float, hl: float, hw: float, ya: float, yb: float, col: Color, top: Color, bh: float, style: int) -> PackedVector2Array:
	var corners := PackedVector2Array()
	for s in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		corners.append(Vector2(cx + ux * hl * s.x - uz * hw * s.y, cz + uz * hl * s.x + ux * hw * s.y))
	if GsiBuildings._area(corners) < 0.0:
		corners.reverse()
	for i in 4:
		var a := corners[i]
		var b := corners[(i + 1) % 4]
		var nn := Vector3(b.y - a.y, 0.0, -(b.x - a.x)).normalized()
		var L := a.distance_to(b)
		_q(e, Vector3(a.x, ya, a.y), Vector3(b.x, ya, b.y), Vector3(b.x, yb, b.y), Vector3(a.x, yb, a.y), nn, col, [Vector2(0, 0), Vector2(L, 0), Vector2(L, yb - ya), Vector2(0, yb - ya)], bh, style)
	_t(e, Vector3(corners[0].x, yb, corners[0].y), Vector3(corners[1].x, yb, corners[1].y), Vector3(corners[2].x, yb, corners[2].y), Vector3.UP, top, bh, ST_BLANK)
	_t(e, Vector3(corners[0].x, yb, corners[0].y), Vector3(corners[2].x, yb, corners[2].y), Vector3(corners[3].x, yb, corners[3].y), Vector3.UP, top, bh, ST_BLANK)
	return corners


# 航空障害灯 1 個（kind：0 赤の不動光・0.5 赤の明滅・1 白の閃光）
static func _beacon(e: Array, p: Vector3, kind: float, phase: float) -> void:
	var BV: PackedVector3Array = e[6]
	var BU: PackedVector2Array = e[7]
	var BC: PackedColorArray = e[8]
	var col := Color(kind, phase, 0.0)
	for uv in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		BV.append(p)
		BU.append(uv)
		BC.append(col)


func _one(loc0: PackedVector2Array, h: float, kind: int, c0: Vector2, e: Array) -> void:
	var o: Vector3 = e[4]
	var gmin := INF
	for q in loc0:
		gmin = minf(gmin, terrain.height(q.x, q.y))
	if is_nan(gmin) or gmin == INF:
		return
	var o2 := Vector2(o.x, o.z)
	var loc := PackedVector2Array()
	for q in loc0:
		loc.append(q - o2)
	var c := c0 - o2
	var hs := GsiBuildings._hash(int(c0.x * 3.0) * 73856093 ^ int(c0.y * 3.0) * 19349663)
	var hs2 := GsiBuildings._hash(int(c0.x * 5.0) * 83492791 ^ int(c0.y * 5.0) * 2971215073)
	var y0 := gmin - 0.5 - o.y
	var yg := gmin - o.y
	var top := gmin + h - o.y
	var n := loc.size()
	var area := absf(GsiBuildings._area(loc))
	# 塔（鉄塔・電波塔）：細くすぼまる柱。先端と中ほどに白い閃光
	if kind == 2:
		var col := GsiBuildings._hex(0xb8b4ac, 0.6)
		var sc := 0.25
		for i in n:
			var a := loc[i]
			var b := loc[(i + 1) % n]
			var at := c + (a - c) * sc
			var bt := c + (b - c) * sc
			var nn := Vector3(b.y - a.y, 0.4, -(b.x - a.x)).normalized()
			_q(e, Vector3(a.x, y0, a.y), Vector3(b.x, y0, b.y), Vector3(bt.x, top, bt.y), Vector3(at.x, top, at.y), nn, col, GsiBuildings._NOUV, hs, ST_BLANK)
		if h >= 60.0:
			_beacon(e, Vector3(c.x, top + 1.0, c.y), 1.0, hs)
			if h >= 150.0:
				_beacon(e, Vector3(c.x, yg + h * 0.6, c.y), 0.0, hs)
		return
	var rect := GsiBuildings._min_rect(loc)
	var boxy: bool = rect.size() > 0 and area / float(rect.area) > 0.72
	var slender := area < 1800.0
	# 壁の種類：高さ・広さから（日本の街：高層はガラス張りと事務所とタワーマンション、中層は集合住宅が多い）
	var style := ST_OFFICE
	if kind == 1:
		style = ST_STRIP if area < 4000.0 else ST_BLANK
	elif h >= 60.0:
		if hs < 0.42:
			style = ST_GLASS
		elif slender and hs < 0.82:
			style = ST_RESID
	elif h >= 20.0:
		if hs < 0.42:
			style = ST_RESID
		elif hs < 0.80:
			style = ST_OFFICE
		elif hs < 0.92:
			style = ST_STRIP
		else:
			style = ST_GLASS
	else:
		if area > 2500.0:
			style = ST_BLANK if hs < 0.5 else ST_STRIP
		elif hs < 0.45:
			style = ST_RESID
		elif hs < 0.80:
			style = ST_OFFICE
		else:
			style = ST_STRIP
	var wc: Color
	match style:
		ST_GLASS:
			wc = GsiBuildings._hex(WALL_GLASS[int(hs2 * 997.0) % WALL_GLASS.size()], 0.9)
		ST_RESID:
			wc = GsiBuildings._hex(WALL_RESID[int(hs2 * 997.0) % WALL_RESID.size()], 0.80)
		_:
			wc = GsiBuildings._hex(WALL_OFFICE[int(hs2 * 997.0) % WALL_OFFICE.size()], 0.88)
	if kind == 1:
		wc = GsiBuildings._hex(0xc4c0b6, 0.75)
	var rl: Array = ROOF_RESID if style == ST_RESID else ROOF
	var rc := GsiBuildings._hex(rl[int(hs * 311.0) % rl.size()], 0.85)
	# 本体。高い建物の一部は上の方を一段しぼる（頂部のセットバック）
	var crown := h >= 90.0 and boxy and hs2 < 0.45 and area > 500.0
	var ytop := top + 1.1   # パラペットの上端
	var roof_loc := loc
	if crown:
		var ysb := yg + h * (0.80 + 0.12 * hs)
		_prism(e, loc, y0, ysb, -0.5, wc, style, hs, rc, true)
		roof_loc = _shrink(loc, c, 0.70 + 0.14 * hs2)
		_prism(e, roof_loc, ysb - 0.9, ytop, ysb - 0.9 - yg, wc, style, hs, rc, true)
	else:
		_prism(e, loc, y0, ytop, -0.5, wc, style, hs, rc, true)
	var yr := ytop - 0.9
	var roof_top := ytop
	var mast := Vector2(INF, INF)
	# 屋上：塔屋（機械室・階段室）、ヘリポート、アンテナ
	if h >= 20.0 and area > 250.0 and rect.size() > 0:
		var ux: float = rect.ux
		var uz: float = rect.uz
		var k := (0.30 + 0.18 * hs) * (0.74 if crown else 1.0)
		var hl: float = float(rect.hl) * k
		var hw: float = float(rect.hw) * minf(0.6, k * 1.3)
		var heli := h >= 100.0 and boxy and hs2 > 0.35 and float(rect.hw) * (0.72 if crown else 1.0) > 9.0
		# ヘリポートがあれば塔屋は長辺の片側へ寄せる
		var shift: float = float(rect.hl) * (0.72 if crown else 1.0) * (0.45 if heli else (hs2 - 0.5) * 0.5)
		var cx: float = float(rect.cx) + ux * shift
		var cz: float = float(rect.cz) + uz * shift
		var ph := 3.2 + 3.5 * hs + (h * 0.03 if h > 100.0 else 0.0)
		_box(e, cx, cz, ux, uz, hl * (0.5 if heli else 1.0), hw, yr, yr + ph, wc * 0.88, rc * 0.9, hs, ST_BLANK)
		roof_top = yr + ph
		if heli:
			# 緊急離着陸場：屋上の床から少し上げた八角形
			var r := minf(11.0, float(rect.hw) * (0.72 if crown else 1.0) * 0.78)
			var hx: float = float(rect.cx) - ux * float(rect.hl) * (0.72 if crown else 1.0) * 0.38
			var hz: float = float(rect.cz) - uz * float(rect.hl) * (0.72 if crown else 1.0) * 0.38
			var yh := yr + 1.6
			var cen := Vector3(hx, yh, hz)
			for i in 8:
				var a0 := TAU * (i + 0.5) / 8.0
				var a1 := TAU * (i + 1.5) / 8.0
				var d0 := Vector2(cos(a0), sin(a0)) / cos(TAU / 16.0)
				var d1 := Vector2(cos(a1), sin(a1)) / cos(TAU / 16.0)
				# 板の中の位置（−1〜1、H は長辺の向きに合わせる）
				var p0 := Vector3(hx + (ux * d0.x - uz * d0.y) * r, yh, hz + (uz * d0.x + ux * d0.y) * r)
				var p1 := Vector3(hx + (ux * d1.x - uz * d1.y) * r, yh, hz + (uz * d1.x + ux * d1.y) * r)
				_t(e, cen, p0, p1, Vector3.UP, rc, hs, ST_HELI, [Vector2.ZERO, d0, d1])
				_q(e, Vector3(p0.x, yr, p0.z), Vector3(p1.x, yr, p1.z), p1, p0, Vector3(p0.x + p1.x - 2.0 * hx, 0.0, p0.z + p1.z - 2.0 * hz).normalized(), rc * 0.7, GsiBuildings._NOUV, hs, ST_BLANK)
		elif h >= 110.0 and hs2 < 0.22:
			# アンテナ・避雷針の柱（三角の細い柱）
			var mh := h * (0.10 + 0.14 * hs)
			var mr := 0.9 + h * 0.004
			var mc := GsiBuildings._hex(0xd8d6d0, 0.7)
			for i in 3:
				var a0 := TAU * i / 3.0
				var a1 := TAU * (i + 1) / 3.0
				var p0 := Vector3(cx + cos(a0) * mr, roof_top, cz + sin(a0) * mr)
				var p1 := Vector3(cx + cos(a1) * mr, roof_top, cz + sin(a1) * mr)
				var tp := Vector3(cx, roof_top + mh, cz)
				_face(e[0], e[1], e[2], p0, p1, tp, Vector3(cos((a0 + a1) * 0.5), 0.2, sin((a0 + a1) * 0.5)), mc)
				var U: PackedVector2Array = e[3]
				var u2: PackedVector2Array = e[5]
				for k2 in 3:
					U.append(Vector2.ZERO)
					u2.append(Vector2(hs, ST_BLANK))
			roof_top += mh
			mast = Vector2(cx, cz)
	# 航空障害灯：60 m 以上は屋上の角に赤、150 m 以上は明滅し、中間の高さにも不動光
	if h >= 60.0:
		var m := mini(4, roof_loc.size())
		var flashing := 0.5 if h >= 150.0 else 0.0
		for i in m:
			var q := roof_loc[int(float(i) * roof_loc.size() / m)]
			var qq := c + (q - c) * 0.96
			_beacon(e, Vector3(qq.x, ytop + 1.2, qq.y), flashing, hs)
			if h >= 150.0 and not crown:
				var q2 := c + (loc[int(float(i) * loc.size() / m)] - c) * 1.01
				_beacon(e, Vector3(q2.x, yg + h * 0.5, q2.y), 0.0, hs)
		if mast.x != INF:
			_beacon(e, Vector3(mast.x, roof_top + 1.0, mast.y), flashing, hs)


func _attach() -> void:
	var near_end: float = [4000.0, 7000.0, 10000.0, 14000.0][quality]
	var far_end: float = [20000.0, 35000.0, 50000.0, 70000.0][quality]
	for r in _result:
		var key: Vector3i = r[0]
		var e: Array = r[1]
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = e[0]
		arr[Mesh.ARRAY_NORMAL] = e[1]
		arr[Mesh.ARRAY_COLOR] = e[2]
		arr[Mesh.ARRAY_TEX_UV] = e[3]
		arr[Mesh.ARRAY_TEX_UV2] = e[5]
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		mesh.surface_set_material(0, material)
		var mi := MeshInstance3D.new()
		mi.name = "街_%d_%d_%s" % [key.x, key.y, "高" if key.z == 1 else "低"]
		mi.mesh = mesh
		mi.position = e[4]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = far_end if key.z == 1 else near_end
		mi.visibility_range_end_margin = 500.0
		add_child(mi)
		if not (e[6] as PackedVector3Array).is_empty():
			var bm := _beacon_mesh(e[6], e[7], e[8])
			bm.name = "障害灯_%d_%d" % [key.x, key.y]
			bm.position = e[4]
			bm.visibility_range_end = minf(far_end, 60000.0)
			add_child(bm)
	_result = []


func _beacon_mesh(V: PackedVector3Array, U: PackedVector2Array, C: PackedColorArray) -> MeshInstance3D:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = V
	arr[Mesh.ARRAY_TEX_UV] = U
	arr[Mesh.ARRAY_COLOR] = C
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, beacon_material)
	# 板はシェーダーの中で広げるので、外接箱を少し大きくしておく（画面の端で消えないように）
	mesh.custom_aabb = AABB(Vector3(-CELL, -100.0, -CELL), Vector3(CELL * 2.0, 1000.0, CELL * 2.0))
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


# 灯りの入り具合（0 昼 〜 1 夜）：日没の少し前から点き始める（太陽が低い＝ sun_low が 1 に近い）
static func night_level(twilight: float, sun_low: float) -> float:
	return clampf(0.25 * smoothstep(0.75, 1.0, sun_low) + 0.75 * smoothstep(0.0, 0.5, twilight), 0.0, 1.0)


# 時刻が変わったとき（main.gd の _set_sun から）：窓の明かりと障害灯。twilight は 0 昼 〜 1 夜、sun_low は太陽が低いと 1
func set_light(twilight: float, sun_low: float, fog_density: float, exposure: float, sky_top := Color(0.07, 0.20, 0.52), sky_horizon := Color(0.70, 0.77, 0.85)) -> void:
	var night := night_level(twilight, sun_low)
	if material is ShaderMaterial:
		(material as ShaderMaterial).set_shader_parameter("night", night)
		(material as ShaderMaterial).set_shader_parameter("lit_gain", 1.0 / maxf(0.5, exposure))
		(material as ShaderMaterial).set_shader_parameter("sky_top", Vector3(sky_top.r, sky_top.g, sky_top.b))
		(material as ShaderMaterial).set_shader_parameter("sky_horizon", Vector3(sky_horizon.r, sky_horizon.g, sky_horizon.b))
		(material as ShaderMaterial).set_shader_parameter("fill", 0.30 * (1.0 - 0.8 * twilight))
		var gr := Color(0.20, 0.21, 0.22).lerp(Color(0.03, 0.03, 0.04), twilight)
		(material as ShaderMaterial).set_shader_parameter("ground_ref", Vector3(gr.r, gr.g, gr.b))
	if beacon_material:
		beacon_material.set_shader_parameter("night", night)
		beacon_material.set_shader_parameter("fog_density", fog_density)
		beacon_material.set_shader_parameter("gain", 1.0 / maxf(0.5, exposure))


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
