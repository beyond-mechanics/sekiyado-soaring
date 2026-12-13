# 8 km 四方の外の建物を、国土地理院の「最適化ベクトルタイル」（optimal_bvmap-v1、ズーム 16 ≒ 500 m 四方、建築物 BldA）から
# 飛行中に取得して、実際の形のとおり立体にする。形の作り方（壁・窓・切妻／寄棟／陸屋根・屋根の色を航空写真から）は
# 8 km 四方の中の建物（Electron 版 src/world/osm.js の buildOsmBuildings）と同じ。高さはデータに無いので、種類と面積から推定：
#   3101 普通建物 … 住宅は 2 階建て（ときどき平屋）、大きい物は倉庫・工場
#   3102 堅ろう建物 … 鉄筋コンクリートなど。面積に応じて 3〜7 階
#   3103 高層建物 … 10〜20 階
#   3111・3112 無壁舎 … 屋根だけの低い建物
# 取得したタイルは user://gsi_cache/ に保存して次から使う。頂点の計算は裏のスレッド。
# 出典：国土地理院（地理院タイル：最適化ベクトルタイル）。利用規約 https://maps.gsi.go.jp/development/ichiran.html
class_name GsiBuildings
extends Node3D

const ZOOM := 16
const CACHE := PhotoStream.CACHE

var base_url := PhotoStream.BASE
var terrain: Terrain = null
var stream: PhotoStream = null
var skyline: CitySkyline = null   # 高さの分かっている建物（OSM）。同じ建物はそちらで描く
var material: Material = null
var radius := 2400.0
var exclude := Rect2()
var region := Rect2()
var tiles := {}            # Vector2i(tx, ty) → {node, task, result, state}
var enabled := true
var offline := false
var total := 0
var _timer := 0.0
var _net_fail := 0
var _downloading := 0
const MAX_DL := 4


func setup(t: Terrain, ps: PhotoStream, mat: Material, quality: int) -> void:
	terrain = t
	stream = ps
	material = mat
	radius = [900.0, 1600.0, 2400.0, 3200.0][quality]
	exclude = Rect2(t.wxmin, t.wzmin, t.wsize, t.wsize)
	region = t.kanto.rect().grow(-3000.0)
	DirAccess.make_dir_recursive_absolute(CACHE)


func set_enabled(on: bool) -> void:
	enabled = on
	visible = on


# 試験用（tests）：建物があるか（通信できない・切ってあるときは自動配置の家に任せる）
func active() -> bool:
	return enabled and not offline


func _process(dt: float) -> void:
	_collect()
	if not enabled:
		return
	_timer -= dt
	if _timer > 0.0:
		return
	_timer = 0.5
	var cam := get_viewport().get_camera_3d()
	if cam:
		_update(cam.global_position)


# ---- タイルの範囲（ウェブメルカトル）とローカル座標の換算 ----
static func tile_rect(tx: int, ty: int) -> Rect2:
	var n := pow(2.0, ZOOM)
	var lon0 := tx / n * 360.0 - 180.0
	var lon1 := (tx + 1) / n * 360.0 - 180.0
	var lat0 := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * ty / n))))
	var lat1 := rad_to_deg(atan(sinh(PI * (1.0 - 2.0 * (ty + 1) / n))))
	var m_lon := 111320.0 * cos(deg_to_rad(PhotoStream.LAT0))
	var x0 := (lon0 - PhotoStream.LON0) * m_lon
	var x1 := (lon1 - PhotoStream.LON0) * m_lon
	var z0 := -(lat0 - PhotoStream.LAT0) * PhotoStream.M_LAT
	var z1 := -(lat1 - PhotoStream.LAT0) * PhotoStream.M_LAT
	return Rect2(x0, z0, x1 - x0, z1 - z0)


func _update(p: Vector3) -> void:
	var m_lon := 111320.0 * cos(deg_to_rad(PhotoStream.LAT0))
	var lat := PhotoStream.LAT0 - p.z / PhotoStream.M_LAT
	var lon := PhotoStream.LON0 + p.x / m_lon
	var c := PhotoStream.merc(lat, lon, ZOOM) / 256.0
	var ct := Vector2i(floori(c.x), floori(c.y))
	var n := ceili(radius / 480.0) + 1
	var todo := []
	for dy in range(-n, n + 1):
		for dx in range(-n, n + 1):
			var t := Vector2i(ct.x + dx, ct.y + dy)
			if tiles.has(t):
				continue
			var r := tile_rect(t.x, t.y)
			if exclude.encloses(r) or not region.encloses(r):
				continue
			var d := _dist(r, p)
			if d <= radius:
				todo.append([d, t, r])
	todo.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var running := 0
	for k in tiles:
		if tiles[k].task >= 0:
			running += 1
	for e in todo:
		if _downloading >= MAX_DL or running >= 2:
			break
		var t: Vector2i = e[1]
		var r: Rect2 = e[2]
		# 屋根の色に使う航空写真を待つ（通信なし・失敗なら灰色の屋根）
		var imgs := _photos_for(r)
		if imgs.is_empty() and stream and stream.enabled and not stream.offline and not _photo_failed(r):
			continue
		var tile := {"node": null, "task": -1, "result": [], "rect": r}
		tiles[t] = tile
		_fetch(t, tile, imgs)
		running += 1
	for k in tiles.keys():
		var tile: Dictionary = tiles[k]
		if tile.task < 0 and tile.has("done") and _dist(tile.rect, p) > radius * 1.3:
			if tile.node:
				tile.node.queue_free()
				total -= int(tile.get("count", 0))
			tiles.erase(k)


func _dist(r: Rect2, p: Vector3) -> float:
	var dx := maxf(0.0, maxf(r.position.x - p.x, p.x - r.end.x))
	var dz := maxf(0.0, maxf(r.position.y - p.z, p.z - r.end.y))
	return sqrt(dx * dx + dz * dz)


# タイルに重なる写真の区画（photo_stream.gd の Image）。全部そろっていなければ空
func _photos_for(r: Rect2) -> Dictionary:
	var out := {}
	if stream == null or not stream.enabled:
		return out
	var S := PhotoStream.SLOT
	for sz in range(floori(r.position.y / S), floori(r.end.y / S) + 1):
		for sx in range(floori(r.position.x / S), floori(r.end.x / S) + 1):
			var s := Vector2i(sx, sz)
			var img: Image = stream.slot_images.get(s)
			if img == null:
				return {}
			out[s] = img
	return out


func _photo_failed(r: Rect2) -> bool:
	var S := PhotoStream.SLOT
	for sz in range(floori(r.position.y / S), floori(r.end.y / S) + 1):
		for sx in range(floori(r.position.x / S), floori(r.end.x / S) + 1):
			if stream.failed.has(Vector2i(sx, sz)):
				return true
	return false


# ---- 取得 ----
func _fetch(t: Vector2i, tile: Dictionary, imgs: Dictionary) -> void:
	var path := CACHE + "bv%d_%d_%d.pbf" % [ZOOM, t.x, t.y]
	var body := PackedByteArray()
	if FileAccess.file_exists(path):
		body = FileAccess.get_file_as_bytes(path)
	elif not offline:
		_downloading += 1
		body = await _download("%s/optimal_bvmap-v1/%d/%d/%d.pbf" % [base_url, ZOOM, t.x, t.y])
		_downloading -= 1
		if body.size() > 0:
			var f := FileAccess.open(path, FileAccess.WRITE)
			if f:
				f.store_buffer(body)
	if not is_instance_valid(self) or not tiles.has(t):
		return
	if body.size() == 0:
		tile.done = true
		return
	tile.task = WorkerThreadPool.add_task(_build.bind(tile, body, t, imgs))


func _download(url: String) -> PackedByteArray:
	var req := HTTPRequest.new()
	req.timeout = 15.0
	add_child(req)
	var body := PackedByteArray()
	if req.request(url, ["User-Agent: sekiyado-soaring-sim (aviation club flight simulator, cached)"]) == OK:
		var res: Array = await req.request_completed
		if res[0] == HTTPRequest.RESULT_SUCCESS and res[1] == 200:
			body = res[3]
			_net_fail = 0
		elif res[0] != HTTPRequest.RESULT_SUCCESS:
			_net_fail += 1
			if _net_fail >= 6:
				offline = true
				push_warning("地理院のベクトルタイルに接続できないため、8 km 四方の外の建物は自動配置にします")
	req.queue_free()
	return body


func _collect() -> void:
	for k in tiles:
		var tile: Dictionary = tiles[k]
		if tile.task >= 0 and WorkerThreadPool.is_task_completed(tile.task):
			WorkerThreadPool.wait_for_task_completion(tile.task)
			tile.task = -1
			tile.done = true
			var res: Array = tile.result
			tile.result = []
			if res.size() == 0 or (res[0] as PackedVector3Array).is_empty():
				continue
			var arr := []
			arr.resize(Mesh.ARRAY_MAX)
			arr[Mesh.ARRAY_VERTEX] = res[0]
			arr[Mesh.ARRAY_NORMAL] = res[1]
			arr[Mesh.ARRAY_COLOR] = res[2]
			arr[Mesh.ARRAY_TEX_UV] = res[3]
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			mesh.surface_set_material(0, material)
			var mi := MeshInstance3D.new()
			mi.name = "建物_%d_%d" % [k.x, k.y]
			mi.mesh = mesh
			mi.position = res[4]
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mi)
			tile.node = mi
			tile.count = res[5]
			total += int(res[5])


func _exit_tree() -> void:
	for k in tiles:
		if tiles[k].task >= 0:
			WorkerThreadPool.wait_for_task_completion(tiles[k].task)
			tiles[k].task = -1


# ---- Mapbox Vector Tile（protobuf）の読み取り：BldA 層の多角形だけ ----
static func _varint(b: PackedByteArray, st: Array) -> int:
	var r := 0
	var sh := 0
	while true:
		var c := b[st[0]]
		st[0] += 1
		r |= (c & 0x7f) << sh
		sh += 7
		if c < 0x80:
			break
	return r


# [{"code": int, "rings": Array[PackedVector2Array]}]（座標はタイルの中の 0〜extent）
static func decode_bldg(b: PackedByteArray) -> Array:
	if b.size() > 2 and b[0] == 0x1f and b[1] == 0x8b:
		b = b.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var out := []
	var st := [0]
	while st[0] < b.size():
		var key := _varint(b, st)
		var wt := key & 7
		if wt == 2:
			var l := _varint(b, st)
			if key >> 3 == 3:
				_layer(b.slice(st[0], st[0] + l), out)
			st[0] += l
		elif wt == 0:
			_varint(b, st)
		elif wt == 5:
			st[0] += 4
		elif wt == 1:
			st[0] += 8
	return out


static func _layer(b: PackedByteArray, out: Array) -> void:
	var st := [0]
	var name := ""
	var feats := []
	var keys := []
	var vals := []
	var extent := 4096
	while st[0] < b.size():
		var key := _varint(b, st)
		var f := key >> 3
		var wt := key & 7
		if wt == 2:
			var l := _varint(b, st)
			var sub := b.slice(st[0], st[0] + l)
			st[0] += l
			if f == 1:
				name = sub.get_string_from_utf8()
				if name != "BldA":
					return
			elif f == 2:
				feats.append(sub)
			elif f == 3:
				keys.append(sub.get_string_from_utf8())
			elif f == 4:
				vals.append(_value(sub))
		elif wt == 0:
			var v := _varint(b, st)
			if f == 5:
				extent = v
		elif wt == 5:
			st[0] += 4
		elif wt == 1:
			st[0] += 8
	if name != "BldA":
		return
	var ki := keys.find("vt_code")
	for fb in feats:
		var tags := PackedInt32Array()
		var geom := PackedInt32Array()
		var gtype := 0
		var s2 := [0]
		while s2[0] < fb.size():
			var key := _varint(fb, s2)
			var f := key >> 3
			var wt := key & 7
			if wt == 2:
				var l := _varint(fb, s2)
				var e: int = s2[0] + l
				var arr := PackedInt32Array()
				while s2[0] < e:
					arr.append(_varint(fb, s2))
				if f == 2:
					tags = arr
				elif f == 4:
					geom = arr
			elif wt == 0:
				var v := _varint(fb, s2)
				if f == 3:
					gtype = v
			elif wt == 5:
				s2[0] += 4
			elif wt == 1:
				s2[0] += 8
		if gtype != 3:
			continue
		var code := 3101
		for i in range(0, tags.size() - 1, 2):
			if tags[i] == ki and tags[i + 1] < vals.size():
				code = int(vals[tags[i + 1]])
		out.append({"code": code, "rings": _rings(geom), "extent": extent})


static func _value(b: PackedByteArray) -> Variant:
	var st := [0]
	while st[0] < b.size():
		var key := _varint(b, st)
		var f := key >> 3
		var wt := key & 7
		if wt == 0:
			var v := _varint(b, st)
			if f == 6:
				return (v >> 1) ^ -(v & 1)
			return v
		elif wt == 2:
			var l := _varint(b, st)
			var s := b.slice(st[0], st[0] + l).get_string_from_utf8()
			st[0] += l
			return s
		elif wt == 5:
			var v := b.decode_float(st[0])
			st[0] += 4
			return v
		elif wt == 1:
			var v := b.decode_double(st[0])
			st[0] += 8
			return v
	return 0


static func _rings(g: PackedInt32Array) -> Array:
	var rings := []
	var cur := PackedVector2Array()
	var x := 0
	var y := 0
	var i := 0
	while i < g.size():
		var cmd := g[i] & 7
		var cnt := g[i] >> 3
		i += 1
		if cmd == 7:
			if cur.size() >= 3:
				rings.append(cur)
			cur = PackedVector2Array()
			continue
		for k in cnt:
			if i + 1 >= g.size() + 1:
				break
			var dx := (g[i] >> 1) ^ -(g[i] & 1)
			var dy := (g[i + 1] >> 1) ^ -(g[i + 1] & 1)
			i += 2
			x += dx
			y += dy
			if cmd == 1 and cur.size() > 0:
				if cur.size() >= 3:
					rings.append(cur)
				cur = PackedVector2Array()
			cur.append(Vector2(x, y))
	return rings


# ---- 立体にする（別スレッド） ----
const WALL_HOUSE := [0xd6cfc0, 0xc9c1b0, 0xbdb4a2, 0xb0a691, 0xcfcbc2, 0x93877a, 0xa7a29a, 0x8a7d6c, 0xc2b7a0, 0xdcd7cc]
const WALL_WORK := [0xb7bab6, 0xa6adae, 0xc3c2ba, 0x98a2a5, 0x8f9a92, 0xaeb0a8]
const NO_WINDOW_V := 0.9


static func _hash(n: int) -> float:
	var h := (n * 2654435761) & 0xffffffff
	h ^= h >> 15
	h = (h * 2246822519) & 0xffffffff
	h ^= h >> 13
	return float(h & 0xffffffff) / 4294967296.0


static func _hex(c: int, k: float) -> Color:
	return Color8((c >> 16) & 255, (c >> 8) & 255, c & 255).srgb_to_linear() * k


func _build(tile: Dictionary, body: PackedByteArray, t: Vector2i, imgs: Dictionary) -> void:
	var feats := decode_bldg(body)
	var r: Rect2 = tile.rect
	var center := Vector3(r.get_center().x, 0.0, r.get_center().y)
	var V := PackedVector3Array()
	var N := PackedVector3Array()
	var C := PackedColorArray()
	var U := PackedVector2Array()
	var count := 0
	var clip := PackedVector2Array()
	for f in feats:
		var ext := float(f.extent)
		clip = PackedVector2Array([Vector2(0, 0), Vector2(ext, 0), Vector2(ext, ext), Vector2(0, ext)])
		for ring in f.rings:
			# 面積の符号（MVT は y 下向きで外周が正）。穴は無視
			if _area(ring) <= 0.0:
				continue
			# タイルの端で切る（隣のタイルの同じ建物と重ならないように）
			var parts := Geometry2D.intersect_polygons(ring, clip)
			for part in parts:
				var loc := PackedVector2Array()
				for q in part:
					loc.append(Vector2(r.position.x + q.x / ext * r.size.x - center.x, r.position.y + q.y / ext * r.size.y - center.z))
				if _one(loc, int(f.code), center, imgs, V, N, C, U):
					count += 1
	tile.result = [V, N, C, U, center, count]


# 1 棟。ローカル座標（タイルの中心が原点）の輪郭 loc（x 東・z 南、正の向き）
func _one(loc: PackedVector2Array, code: int, center: Vector3, imgs: Dictionary, V: PackedVector3Array, N: PackedVector3Array, C: PackedColorArray, U: PackedVector2Array) -> bool:
	# 正の向き（x 東・z 南の右回り＝ Electron 版と同じ）にそろえる
	var a0 := _area(loc)
	if absf(a0) < 8.0 or absf(a0) > 60000.0:
		return false
	if a0 < 0.0:
		loc.reverse()
	var area := absf(a0)
	var cx := 0.0
	var cz := 0.0
	for q in loc:
		cx += q.x
		cz += q.y
	cx /= loc.size()
	cz /= loc.size()
	if exclude.has_point(Vector2(cx + center.x, cz + center.z)):
		return false
	if skyline and skyline.covers(cx + center.x, cz + center.z):
		return false
	var h := _hash(int(cx * 7.0 + center.x) * 73856093 ^ int(cz * 7.0 + center.z) * 19349663)
	var work := area > 600.0 or code == 3111 or code == 3112
	var eave := 6.0
	match code:
		3101:
			if area < 40.0:
				eave = 2.6
			elif not work:
				eave = 3.3 if h < 0.25 else 6.0
			else:
				eave = 6.5 if area < 1500.0 else 8.5
		3102:
			eave = (3.0 + floorf(h * 5.0)) * 3.1 if area > 150.0 else 7.5 + 3.0 * h
		3103:
			eave = (10.0 + floorf(h * 11.0)) * 3.2
		_:
			eave = 3.2
	var gmin := INF
	var gmax := -INF
	for q in loc:
		var y := terrain.height(q.x + center.x, q.y + center.z)
		gmin = minf(gmin, y)
		gmax = maxf(gmax, y)
	var y0 := gmin - 0.3
	var y_top := gmax + eave
	var wl: Array = WALL_WORK if (work or code != 3101) else WALL_HOUSE
	var wc := _hex(wl[int(h * 97.0) % wl.size()], 0.55 if (work or code != 3101) else 0.45)
	var windows := not work
	# 壁
	var along := 0.0
	var n := loc.size()
	for i in n:
		var a := loc[i]
		var c := loc[(i + 1) % n]
		var L := a.distance_to(c)
		var nn := Vector3(c.y - a.y, 0.0, -(c.x - a.x)).normalized()
		var u0 := along / 3.6
		var u1 := (along + L) / 3.6
		var vt := (y_top - y0 - 0.3) / 2.9
		var uvs := [Vector2(u0, 0.04), Vector2(u1, 0.04), Vector2(u1, vt), Vector2(u0, vt)] if windows else [Vector2(0.1, NO_WINDOW_V), Vector2(0.2, NO_WINDOW_V), Vector2(0.2, NO_WINDOW_V), Vector2(0.1, NO_WINDOW_V)]
		_quad(V, N, C, U, Vector3(a.x, y0, a.y), Vector3(c.x, y0, c.y), Vector3(c.x, y_top, c.y), Vector3(a.x, y_top, a.y), nn, wc, uvs)
		along += L
	# 屋根の色：航空写真の屋根の部分（輪郭の中の数点）の平均。影や霞で暗いので少し持ち上げる
	var rc := Color(0, 0, 0)
	var ns := 0
	for fxz in [Vector2(0, 0), Vector2(0.3, 0), Vector2(-0.3, 0), Vector2(0, 0.3), Vector2(0, -0.3)]:
		var px: float = cx + (loc[0].x - cx) * fxz.x
		var pz: float = cz + (loc[0].y - cz) * fxz.y
		if not Geometry2D.is_point_in_polygon(Vector2(px, pz), loc):
			continue
		var s = _photo(imgs, px + center.x, pz + center.z)
		if s == null:
			continue
		rc += s
		ns += 1
	var roof := Color(0.40, 0.415, 0.43)
	if ns > 0:
		roof = rc / ns
	roof = Color.from_hsv(roof.h, minf(roof.s, 0.45), clampf(roof.v * 1.1, 0.14, 0.7))
	roof = roof.srgb_to_linear()
	# 屋根：長方形に近い低い建物は外接長方形に勾配屋根、そうでなければ陸屋根
	var rect := _min_rect(loc)
	var rectness: float = area / float(rect.area) if rect.size() > 0 else 0.0
	var pitched: bool = rect.size() > 0 and rectness > 0.78 and area < 3000.0 and rect.hw > 1.5 and (code == 3101 or code == 3111)
	if pitched:
		var o := 0.45
		var hl: float = rect.hl + o
		var hw: float = rect.hw + o
		var ux: float = rect.ux
		var uz: float = rect.uz
		var vx := -uz
		var vz := ux
		var P := func(u: float, v: float, y: float) -> Vector3: return Vector3(rect.cx + ux * u + vx * v, y, rect.cz + uz * u + vz * v)
		var pitch := 0.2 if work else 0.5
		var rise: float = rect.hw * pitch
		var yE := y_top - o * pitch
		var yR := y_top + rise
		var hip: bool = not work and h > 0.45 and float(rect.hl) > float(rect.hw) * 1.05
		var ridge: float = maxf(0.0, hl - hw) if hip else hl
		_quad(V, N, C, U, P.call(-hl, hw, yE), P.call(hl, hw, yE), P.call(ridge, 0.0, yR), P.call(-ridge, 0.0, yR), Vector3(vx * pitch, 1, vz * pitch).normalized(), roof)
		_quad(V, N, C, U, P.call(hl, -hw, yE), P.call(-hl, -hw, yE), P.call(-ridge, 0.0, yR), P.call(ridge, 0.0, yR), Vector3(-vx * pitch, 1, -vz * pitch).normalized(), roof)
		if hip:
			var sp := hw / maxf(0.01, hl - ridge) * pitch
			_tri(V, N, C, U, P.call(hl, -hw, yE), P.call(hl, hw, yE), P.call(ridge, 0.0, yR), Vector3(ux * sp, 1, uz * sp).normalized(), roof)
			_tri(V, N, C, U, P.call(-hl, hw, yE), P.call(-hl, -hw, yE), P.call(-ridge, 0.0, yR), Vector3(-ux * sp, 1, -uz * sp).normalized(), roof)
		else:
			_tri(V, N, C, U, P.call(rect.hl, -rect.hw, y_top), P.call(rect.hl, rect.hw, y_top), P.call(rect.hl, 0.0, y_top + rise), Vector3(ux, 0, uz), wc)
			_tri(V, N, C, U, P.call(-rect.hl, rect.hw, y_top), P.call(-rect.hl, -rect.hw, y_top), P.call(-rect.hl, 0.0, y_top + rise), Vector3(-ux, 0, -uz), wc)
			_quad(V, N, C, U, P.call(-hl, hw, yE), P.call(hl, hw, yE), P.call(hl, -hw, yE), P.call(-hl, -hw, yE), Vector3(0, -1, 0), roof * 0.5)
	else:
		var top := y_top + 0.4
		var tri := Geometry2D.triangulate_polygon(loc)
		for i in range(0, tri.size(), 3):
			var p0 := loc[tri[i]]
			var p1 := loc[tri[i + 1]]
			var p2 := loc[tri[i + 2]]
			_tri(V, N, C, U, Vector3(p0.x, top, p0.y), Vector3(p1.x, top, p1.y), Vector3(p2.x, top, p2.y), Vector3.UP, roof)
		# パラペット
		for i in n:
			var a := loc[i]
			var c := loc[(i + 1) % n]
			var nn := Vector3(c.y - a.y, 0.0, -(c.x - a.x)).normalized()
			_quad(V, N, C, U, Vector3(a.x, y_top, a.y), Vector3(c.x, y_top, c.y), Vector3(c.x, top, c.y), Vector3(a.x, top, a.y), nn, wc)
	return true


func _photo(imgs: Dictionary, x: float, z: float) -> Variant:
	var S := PhotoStream.SLOT
	var s := Vector2i(floori(x / S), floori(z / S))
	var img: Image = imgs.get(s)
	if img == null:
		return null
	var w := img.get_width()
	return img.get_pixel(clampi(int((x - s.x * S) / S * w), 0, w - 1), clampi(int((z - s.y * S) / S * w), 0, w - 1))


static func _area(p: PackedVector2Array) -> float:
	var a := 0.0
	var n := p.size()
	for i in n:
		var q := p[i]
		var r := p[(i + 1) % n]
		a += q.x * r.y - r.x * q.y
	return a * 0.5


# 最小外接長方形（長辺の向き ux, uz、中心、半分の長さ hl・幅 hw）
static func _min_rect(pts: PackedVector2Array) -> Dictionary:
	var h := Geometry2D.convex_hull(pts)
	var best := {}
	for i in h.size() - 1:
		var a := h[i]
		var b := h[i + 1]
		var L := a.distance_to(b)
		if L < 1e-6:
			continue
		var ux := (b.x - a.x) / L
		var uz := (b.y - a.y) / L
		var u0 := INF
		var u1 := -INF
		var v0 := INF
		var v1 := -INF
		for q in h:
			var u := q.x * ux + q.y * uz
			var v := -q.x * uz + q.y * ux
			u0 = minf(u0, u)
			u1 = maxf(u1, u)
			v0 = minf(v0, v)
			v1 = maxf(v1, v)
		var ar := (u1 - u0) * (v1 - v0)
		if best.is_empty() or ar < float(best.area):
			best = {"area": ar, "ux": ux, "uz": uz, "u0": u0, "u1": u1, "v0": v0, "v1": v1}
	if best.is_empty():
		return {}
	var ux: float = best.ux
	var uz: float = best.uz
	var u0: float = best.u0
	var u1: float = best.u1
	var v0: float = best.v0
	var v1: float = best.v1
	if v1 - v0 > u1 - u0:
		var t := ux
		ux = -uz
		uz = t
		var nu0 := v0
		var nu1 := v1
		v0 = -u1
		v1 = -u0
		u0 = nu0
		u1 = nu1
	var cu := (u0 + u1) / 2.0
	var cv := (v0 + v1) / 2.0
	return {"area": best.area, "ux": ux, "uz": uz, "cx": cu * ux - cv * uz, "cz": cu * uz + cv * ux, "hl": (u1 - u0) / 2.0, "hw": (v1 - v0) / 2.0}


const _NOUV := [Vector2(0.1, NO_WINDOW_V), Vector2(0.2, NO_WINDOW_V), Vector2(0.2, NO_WINDOW_V), Vector2(0.1, NO_WINDOW_V)]
static func _quad(V: PackedVector3Array, N: PackedVector3Array, C: PackedColorArray, U: PackedVector2Array, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color, uvs: Array = _NOUV) -> void:
	# Godot は上から見て時計回りが表。Electron（反時計回りが表）と逆なので、並びを反転する
	for k in [0, 1, 2, 0, 2, 3]:
		V.append([a, b, c, d][k])
		N.append(n)
		C.append(col)
		U.append(uvs[k])


static func _tri(V: PackedVector3Array, N: PackedVector3Array, C: PackedColorArray, U: PackedVector2Array, a: Vector3, b: Vector3, c: Vector3, n: Vector3, col: Color) -> void:
	for p in [a, b, c]:
		V.append(p)
		N.append(n)
		C.append(col)
		U.append(Vector2(0.1, NO_WINDOW_V))
