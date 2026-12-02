# 高解像度の航空写真：国土地理院の地理院タイル（全国最新写真（シームレス））を、このアプリの中から取得して保存する。
# scripts/fetch-gsi.mjs（Electron 版）と同じ範囲・同じ座標の換算で、
#   詳細域（滑走路周辺 約 2×3 km）… ズーム 18（約 0.48 m/画素）
#   広域（約 8 km 四方）           … ズーム 16（約 1.9 m/画素）
# を 1 枚ずつに合成し、user://hires/ に JPEG で置く。次の起動から地面の写真がこれに置き換わる。
# 出典：国土地理院（地理院タイル）。利用規約 https://maps.gsi.go.jp/development/ichiran.html
class_name HiresPhoto
extends Node

signal progress(done: int, total: int, text: String)

const BASE := "https://cyberjapandata.gsi.go.jp/xyz/seamlessphoto"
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
	var out := {"source": "国土地理院 地理院タイル（全国最新写真（シームレス））を加工", "created": Time.get_datetime_string_from_system()}
	var samples := []
	for j in jobs:
		var n: Vector2i = j.t1 - j.t0
		var mosaic := Image.create(n.x * 256, n.y * 256, false, Image.FORMAT_RGB8)
		_queue.clear()
		for ty in range(j.t0.y, j.t1.y):
			for tx in range(j.t0.x, j.t1.x):
				_queue.append([j.z, tx, ty, mosaic, Vector2i((tx - j.t0.x) * 256, (ty - j.t0.y) * 256)])
		_active = WORKERS
		for i in WORKERS:
			_worker()
		await _all_finished
		if _failed > _total / 10:
			progress.emit(_done, _total, "取得に失敗したタイルが多いため中止しました（ネットワークを確認してください）")
			return false
		# 地面のメッシュの範囲どおりに切り出して、画素数をそろえる
		var r0: Vector2 = j.p0 - Vector2(j.t0) * 256.0
		var r1: Vector2 = j.p1 - Vector2(j.t0) * 256.0
		var region := mosaic.get_region(Rect2i(Vector2i(floori(r0.x), floori(r0.y)), Vector2i(ceili(r1.x - r0.x), ceili(r1.y - r0.y))))
		var wpx := mini(8192, roundi(r1.x - r0.x))
		var hpx := mini(8192, roundi(r1.y - r0.y))
		region.resize(wpx, hpx, Image.INTERPOLATE_BILINEAR)
		var file := "%s_z%d.jpg" % [j.kind, j.z]
		region.save_jpg(DIR + file, 0.9)
		out[j.kind] = {"file": file, "zoom": j.z, "width": wpx, "height": hpx}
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


func _worker() -> void:
	var req := HTTPRequest.new()
	req.timeout = 20.0
	add_child(req)
	while not _queue.is_empty():
		var t: Array = _queue.pop_back()
		var body := await _tile(req, t[0], t[1], t[2])
		if body.size() > 0:
			var img := Image.new()
			if img.load_jpg_from_buffer(body) == OK:
				img.convert(Image.FORMAT_RGB8)
				(t[3] as Image).blit_rect(img, Rect2i(0, 0, 256, 256), t[4])
		else:
			_failed += 1
		_done += 1
		progress.emit(_done, _total, "高解像度の航空写真を取得中… %d / %d タイル" % [_done, _total])
	req.queue_free()
	_active -= 1
	if _active == 0:
		_all_finished.emit()


# 1 枚取得（一時保存があればそれ）。サーバーの負荷を抑えるため間を空け、失敗は数回までやり直す
func _tile(req: HTTPRequest, z: int, x: int, y: int) -> PackedByteArray:
	var cache := DIR + "cache/%d_%d_%d.jpg" % [z, x, y]
	if FileAccess.file_exists(cache):
		return FileAccess.get_file_as_bytes(cache)
	for attempt in 4:
		if req.request("%s/%d/%d/%d.jpg" % [base_url, z, x, y], ["User-Agent: sekiyado-soaring-sim (aviation club, offline cache)"]) != OK:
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
