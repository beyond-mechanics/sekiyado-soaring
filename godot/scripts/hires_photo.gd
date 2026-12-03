# 高解像度の航空写真：国土地理院の地理院タイル（全国最新写真（シームレス））を、このアプリの中から取得して保存する。
# scripts/fetch-gsi.mjs（Electron 版）と同じ範囲・同じ座標の換算で、
#   詳細域（滑走路周辺 約 2×3 km）… ズーム 18（約 0.48 m/画素）
#   広域（約 8 km 四方）           … ズーム 16（約 1.9 m/画素）
#   遠景（約 50 km 四方）          … ズーム 13（約 16 m/画素）
# を 1 枚ずつに合成し、user://hires/ に JPEG で置く。次の起動から地面の写真がこれに置き換わる。
# あわせて詳細域の標高を DEM5A（5 m メッシュ、ズーム 15）から約 4 m 間隔で取り直す（堤防・土手の起伏がくっきりする）。
# 出典：国土地理院（地理院タイル）。利用規約 https://maps.gsi.go.jp/development/ichiran.html
class_name HiresPhoto
extends Node

signal progress(done: int, total: int, text: String)

const BASE := "https://cyberjapandata.gsi.go.jp/xyz"
const DEM_ZOOM := 15
const MID_ZOOM := 13
const MID_HALF := 25000.0
const DEM_STEP := 4.0
const DIR := "user://hires/"
const C_EARTH := 40075016.686
const WORKERS := 4

var base_url := BASE        # テスト用に差し替えられる
var _queue := []
var _done := 0
var _total := 0
var _active := 0
var _failed := 0
signal _all_finished


static func available() -> bool:
	return FileAccess.file_exists(DIR + "hires.json")


static func info() -> Dictionary:
	var f := FileAccess.open(DIR + "hires.json", FileAccess.READ)
	if f == null:
		return {}
	var d: Variant = JSON.parse_string(f.get_as_text())
	return d if d is Dictionary else {}


# 保存した写真を地面のテクスチャにする（kind = "detail" / "wide"）
static func texture(kind: String) -> Texture2D:
	var inf := info()
	if not inf.has(kind):
		return null
	var img := Image.load_from_file(DIR + String(inf[kind].file))
	if img == null or img.is_empty():
		return null
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


# 取り直した詳細域の標高（無ければ空）。{"segx", "segz", "heights": PackedFloat64Array}
static func dem() -> Dictionary:
	var inf := info()
	if not inf.has("dem"):
		return {}
	var b := FileAccess.get_file_as_bytes(DIR + String(inf.dem.file))
	var segx := int(inf.dem.segx)
	var segz := int(inf.dem.segz)
	if b.size() != (segx + 1) * (segz + 1) * 4:
		return {}
	return {"segx": segx, "segz": segz, "heights": PackedFloat64Array(Array(b.to_float32_array()))}


static func remove() -> void:
	var d := DirAccess.open(DIR)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)


# ---- 座標：Web メルカトルのピクセルを、原点の緯度での地上距離 [m] に換算（同梱データと同じ） ----
static func _mpp(lat: float, z: int) -> float:
	return C_EARTH * cos(deg_to_rad(lat)) / (256.0 * pow(2.0, z))


static func _merc(lat: float, lon: float, z: int) -> Vector2:
	var n := 256.0 * pow(2.0, z)
	return Vector2((lon + 180.0) / 360.0 * n, (1.0 - asinh(tan(deg_to_rad(lat))) / PI) / 2.0 * n)


# 取得して保存する。成功で true。meta = terrain.json、det = detail.json
func fetch(meta: Dictionary, det: Dictionary, zoom := 18, wide_zoom := 16) -> bool:
	DirAccess.make_dir_recursive_absolute(DIR + "cache")
	var lat: float = meta.lat
	var lon: float = meta.lon
	var jobs := [
		{"kind": "detail", "z": zoom, "x": float(det.xmin), "zz": float(det.zmin), "w": float(det.width), "d": float(det.depth)},
		{"kind": "wide", "z": wide_zoom, "x": float(meta.xmin), "zz": float(meta.zmin), "w": float(meta.size), "d": float(meta.size)},
		# 遠景：約 50 km 四方（土地被覆の mid 格子と同じ範囲）をズーム 13（約 16 m/画素）で
		{"kind": "mid", "z": MID_ZOOM, "x": -MID_HALF, "zz": -MID_HALF, "w": 2.0 * MID_HALF, "d": 2.0 * MID_HALF, "max": 4096},
	]
	# 必要なタイルを数える
	for j in jobs:
		var o := _merc(lat, lon, j.z)
		var m := _mpp(lat, j.z)
		j.p0 = o + Vector2(j.x, j.zz) / m
		j.p1 = o + Vector2(j.x + j.w, j.zz + j.d) / m
		j.t0 = Vector2i(floori(j.p0.x / 256.0), floori(j.p0.y / 256.0))
		j.t1 = Vector2i(ceili(j.p1.x / 256.0), ceili(j.p1.y / 256.0))
		_total += (j.t1.x - j.t0.x) * (j.t1.y - j.t0.y)
	var dem_o := _merc(lat, lon, DEM_ZOOM)
	var dem_m := _mpp(lat, DEM_ZOOM)
	var dt0 := Vector2i(floori((dem_o.x + float(det.xmin) / dem_m) / 256.0), floori((dem_o.y + float(det.zmin) / dem_m) / 256.0))
	var dt1 := Vector2i(ceili((dem_o.x + (float(det.xmin) + float(det.width)) / dem_m) / 256.0), ceili((dem_o.y + (float(det.zmin) + float(det.depth)) / dem_m) / 256.0))
	_total += (dt1.x - dt0.x) * (dt1.y - dt0.y)
	var out := {"source": "国土地理院 地理院タイル（全国最新写真（シームレス）・DEM5A）を加工", "created": Time.get_datetime_string_from_system()}
	var samples := []
	for j in jobs:
		var n: Vector2i = j.t1 - j.t0
		var mosaic := Image.create(n.x * 256, n.y * 256, false, Image.FORMAT_RGB8)
		_queue.clear()
		for ty in range(j.t0.y, j.t1.y):
			for tx in range(j.t0.x, j.t1.x):
				_queue.append(["seamlessphoto", j.z, tx, ty, mosaic, Vector2i((tx - j.t0.x) * 256, (ty - j.t0.y) * 256)])
		await _run_queue()
		if _failed > _total / 10:
			progress.emit(_done, _total, "取得に失敗したタイルが多いため中止しました（ネットワークを確認してください）")
			return false
		# 地面のメッシュの範囲どおりに切り出して、画素数をそろえる
		var r0: Vector2 = j.p0 - Vector2(j.t0) * 256.0
		var r1: Vector2 = j.p1 - Vector2(j.t0) * 256.0
		var region := mosaic.get_region(Rect2i(Vector2i(floori(r0.x), floori(r0.y)), Vector2i(ceili(r1.x - r0.x), ceili(r1.y - r0.y))))
		var wpx := mini(int(j.get("max", 8192)), roundi(r1.x - r0.x))
		var hpx := mini(int(j.get("max", 8192)), roundi(r1.y - r0.y))
		region.resize(wpx, hpx, Image.INTERPOLATE_BILINEAR)
		var file := "%s_z%d.jpg" % [j.kind, j.z]
		region.save_jpg(DIR + file, 0.9)
		out[j.kind] = {"file": file, "zoom": j.z, "width": wpx, "height": hpx}
		if j.kind == "mid":
			out[j.kind].rect = [j.x, j.zz, j.w]
			continue   # 霞の補正の目安は滑走路周辺と 8 km 四方の写真で決める
		for k in 4000:
			samples.append(region.get_pixel(randi() % wpx, randi() % hpx))
	# 霞の除去（チャンネルごとのレベル補正。fetch-gsi.mjs と同じ 0.5〜99.5 %）。地面のシェーダーで掛ける
	var lo := []
	var hi := []
	for c in 3:
		var a := []
		for p in samples:
			a.append(p[c])
		a.sort()
		lo.append(a[int(a.size() * 0.005)])
		hi.append(a[mini(a.size() - 1, int(a.size() * 0.995))])
	out.levels = {"lo": lo, "hi": hi}
	# ---- DEM5A → 詳細域の標高グリッド（同梱の detail.json と同じ範囲、約 4 m 間隔）----
	var dem_tiles := {}
	_queue.clear()
	for ty in range(dt0.y, dt1.y):
		for tx in range(dt0.x, dt1.x):
			var holder := {}
			dem_tiles[Vector2i(tx, ty)] = holder
			_queue.append(["dem5a_png", DEM_ZOOM, tx, ty, holder, Vector2i.ZERO])
	await _run_queue()
	var segx := roundi(float(det.width) / DEM_STEP)
	var segz := roundi(float(det.depth) / DEM_STEP)
	var hs := PackedFloat32Array()
	hs.resize((segx + 1) * (segz + 1))
	var dsx := int(det.segx)
	var dsz := int(det.segz)
	var old := PackedFloat64Array(det.heights)
	var missing := 0
	for jz in segz + 1:
		for ix in segx + 1:
			var x := float(det.xmin) + float(det.width) * ix / segx
			var z := float(det.zmin) + float(det.depth) * jz / segz
			var px := dem_o + Vector2(x, z) / dem_m
			var key := Vector2i(floori(px.x / 256.0), floori(px.y / 256.0))
			var h := NAN
			var tile: Dictionary = dem_tiles.get(key, {})
			if tile.has("data"):
				var d: PackedByteArray = tile.data
				var k := ((floori(px.y) - key.y * 256) * 256 + (floori(px.x) - key.x * 256)) * 3
				var val := d[k] * 65536 + d[k + 1] * 256 + d[k + 2]
				if val != 8388608:
					h = (val if val < 8388608 else val - 16777216) * 0.01
			if is_nan(h):
				# 欠測（川面など）は同梱の標高で補う
				var u := clampf((x - float(det.xmin)) / float(det.width) * dsx, 0.0, dsx - 1e-6)
				var v := clampf((z - float(det.zmin)) / float(det.depth) * dsz, 0.0, dsz - 1e-6)
				var i0 := int(u)
				var j0 := int(v)
				var a := u - i0
				var b := v - j0
				var n := dsx + 1
				h = (old[j0 * n + i0] * (1.0 - a) + old[j0 * n + i0 + 1] * a) * (1.0 - b) + (old[(j0 + 1) * n + i0] * (1.0 - a) + old[(j0 + 1) * n + i0 + 1] * a) * b
				missing += 1
			hs[jz * (segx + 1) + ix] = h
	# 欠測が多すぎる（取得に失敗した）ときは標高は取り直さない
	if missing < hs.size() / 2:
		var fd := FileAccess.open(DIR + "dem5a.bin", FileAccess.WRITE)
		fd.store_buffer(hs.to_byte_array())
		fd.close()
		out.dem = {"file": "dem5a.bin", "segx": segx, "segz": segz, "step": DEM_STEP, "missing": missing}
	var f := FileAccess.open(DIR + "hires.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(out))
	f.close()
	# タイルの一時保存は消す
	var d := DirAccess.open(DIR + "cache")
	if d:
		for fn in d.get_files():
			d.remove(fn)
	progress.emit(_total, _total, "完了：次の起動から高解像度の写真で表示します")
	return true


func _run_queue() -> void:
	if _queue.is_empty():
		return
	_active = WORKERS
	for i in WORKERS:
		_worker()
	await _all_finished


func _worker() -> void:
	await get_tree().process_frame   # 一時保存だけで済むときも、呼び出し側が待ち始めてから終わるように
	var req := HTTPRequest.new()
	req.timeout = 20.0
	add_child(req)
	while not _queue.is_empty():
		var t: Array = _queue.pop_back()
		var png: bool = t[0] == "dem5a_png"
		var body := await _tile(req, t[0], t[1], t[2], t[3], "png" if png else "jpg")
		if body.size() > 0:
			var img := Image.new()
			if (img.load_png_from_buffer(body) if png else img.load_jpg_from_buffer(body)) == OK:
				img.convert(Image.FORMAT_RGB8)
				if png:
					(t[4] as Dictionary).data = img.get_data()   # 標高は RGB の 24 bit 値（0.01 m 単位）
				else:
					(t[4] as Image).blit_rect(img, Rect2i(0, 0, 256, 256), t[5])
		elif t[0] == "dem5a_png":
			pass   # 標高タイルが無い所（範囲外）は同梱の標高で補う
		else:
			_failed += 1
		_done += 1
		progress.emit(_done, _total, "高解像度の航空写真を取得中… %d / %d タイル" % [_done, _total])
	req.queue_free()
	_active -= 1
	if _active == 0:
		_all_finished.emit()


# 1 枚取得（一時保存があればそれ）。サーバーの負荷を抑えるため間を空け、失敗は数回までやり直す
func _tile(req: HTTPRequest, layer: String, z: int, x: int, y: int, ext: String) -> PackedByteArray:
	var cache := DIR + "cache/%s_%d_%d_%d.%s" % [layer, z, x, y, ext]
	if FileAccess.file_exists(cache):
		return FileAccess.get_file_as_bytes(cache)
	for attempt in 4:
		if req.request("%s/%s/%d/%d/%d.%s" % [base_url, layer, z, x, y, ext], ["User-Agent: sekiyado-soaring-sim (aviation club, offline cache)"]) != OK:
			await get_tree().create_timer(1.0).timeout
			continue
		var res: Array = await req.request_completed
		if res[0] == HTTPRequest.RESULT_SUCCESS and res[1] == 200:
			var body: PackedByteArray = res[3]
			var f := FileAccess.open(cache, FileAccess.WRITE)
			if f:
				f.store_buffer(body)
			await get_tree().create_timer(0.06).timeout
			return body
		if res[1] == 404:
			return PackedByteArray()
		await get_tree().create_timer(pow(2.0, attempt)).timeout
	return PackedByteArray()
