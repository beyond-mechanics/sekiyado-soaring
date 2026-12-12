# 機体の周りの高解像度の航空写真：国土地理院の地理院タイル（全国最新写真（シームレス）、ズーム 15＝約 3.9 m/画素）を
# 飛んでいる間にアプリの中で取得し、約 1 km 四方の「区画」ごとに遠景・関東の地形のシェーダー（far.gdshader）へ差し込む。
#   ・区画は機体を中心に K×K 個（画質「軽量」8×8＝約 8 km 四方、「標準」12×12、「高」以上 16×16）。Texture2DArray の 1 層が 1 区画で、
#     区画 (ix, iz) は層 (ix mod K) + (iz mod K)·K に置く（機体が動いても入れ替える区画だけ書き換えればよい）。
#   ・どの区画が今どの層に入っているかは K×K の小さな浮動小数テクスチャ（stream_keys）で渡し、合わない所は関東の写真（約 31 m）で描く。
#   ・取得したタイルは user://gsi_cache/ に保存して次から使う（同じ所を何度もダウンロードしない）。ネットにつながらなければ何もしない。
#   ・地理院タイルはウェブメルカトル、地形は正距円筒（原点の緯度で経度を縮める）。どちらも軸がそろっているので、
#     区画の範囲をメルカトルの画素に換算して切り出し、拡大縮小するだけでよい（1 km 四方の中のゆがみは 1 画素未満）。
# 出典：国土地理院（地理院タイル）。利用規約 https://maps.gsi.go.jp/development/ichiran.html
class_name PhotoStream
extends Node

const BASE := "https://cyberjapandata.gsi.go.jp/xyz"
const SLOT := 1024.0          # 区画の 1 辺 [m]（ズーム 15 の既定。家・建物の配置はこの区画の写真を使う）
const PX := 256               # 区画の画素数
# この取得の設定（既定はズーム 15・1 km 区画＝約 4 m/画素。機体のすぐ周りはズーム 16・512 m 区画＝約 2 m/画素の 2 段目を重ねる）
var zoom := 15
var slot := SLOT
var prefix := "stream"
const CACHE := "user://gsi_cache/"
const WORKERS := 4
const LAT0 := 36.01565
const LON0 := 139.81657
const M_LAT := 110574.0
var M_LON := 111320.0 * cos(deg_to_rad(LAT0))

var base_url := BASE           # 画面確認用に差し替えられる（--stream-base=http://...）
var K := 16
var material: ShaderMaterial = null
var region := Rect2()          # 取得する範囲（関東の地形の範囲）
var tex: Texture2DArray = null
var keys_img: Image = null
var keys_tex: ImageTexture = null
var slot_key: Array[Vector2i] = []      # 層ごとに入っている区画（無ければ (−99999, −99999)）
var wanted: Array[Vector2i] = []        # 取得待ちの区画（近い順）
var busy := {}                          # 取得中の区画
var failed := {}                        # 取れなかった区画（しばらく試さない）→ 時刻
var tile_mem := {}                      # メルカトルのタイル（Image）の一時置き場
var tile_order: Array = []
var _center := Vector2i(1 << 30, 0)
var _timer := 0.0
var _workers := 0
var _keys_dirty := false
var offline := false
var loaded_count := 0
var slot_images := {}                   # 区画 → 切り出した写真（Image、auto_scenery.gd が家・木の配置に使う）
const NONE := Vector2i(-99999, -99999)


func setup(mat: ShaderMaterial, quality: int, rect: Rect2, z := 15, k := -1, pre := "stream") -> void:
	material = mat
	region = rect
	zoom = z
	slot = SLOT * pow(2.0, 15 - z)
	prefix = pre
	K = [8, 12, 16, 16][quality] if k < 0 else k
	var blank := Image.create(PX, PX, true, Image.FORMAT_RGB8)
	blank.fill(Color(0.3, 0.3, 0.3))
	var layers: Array[Image] = []
	for i in K * K:
		layers.append(blank)
	tex = Texture2DArray.new()
	tex.create_from_images(layers)
	slot_key.resize(K * K)
	slot_key.fill(NONE)
	keys_img = Image.create(K, K, false, Image.FORMAT_RGF)
	keys_img.fill(Color(-99999.0, -99999.0, 0.0))
	keys_tex = ImageTexture.create_from_image(keys_img)
	material.set_shader_parameter(prefix + "_photo", tex)
	material.set_shader_parameter(prefix + "_keys", keys_tex)
	material.set_shader_parameter(prefix + "_info", Vector4(slot, 1.0 / slot, float(K), 0.0))
	material.set_shader_parameter(prefix + "_on", 1.0)
	DirAccess.make_dir_recursive_absolute(CACHE)


var enabled := true


func set_enabled(on: bool) -> void:
	enabled = on
	if material:
		material.set_shader_parameter(prefix + "_on", 1.0 if on else 0.0)


func _process(dt: float) -> void:
	if not enabled:
		return
	if _keys_dirty:
		keys_tex.update(keys_img)
		_keys_dirty = false
	_timer -= dt
	if _timer > 0.0 or material == null:
		return
	_timer = 0.5
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	update_center(cam.global_position)


# 機体（カメラ）の位置に合わせて、欲しい区画の一覧を作り直す
func update_center(p: Vector3) -> void:
	var c := Vector2i(floori(p.x / slot), floori(p.z / slot))
	if c != _center:
		_center = c
		wanted.clear()
		var h := K / 2
		for dz in range(-h, K - h):
			for dx in range(-h, K - h):
				var s := Vector2i(c.x + dx, c.y + dz)
				var r := Rect2(s.x * slot, s.y * slot, slot, slot)
				if not region.intersects(r):
					continue
				if slot_key[_layer(s)] == s or busy.has(s):
					continue
				wanted.append(s)
		# 近い順（後ろから取り出すので遠い順に並べる）
		wanted.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return (a - c).length_squared() > (b - c).length_squared())
	var now := Time.get_ticks_msec() / 1000.0
	while _workers < WORKERS and not wanted.is_empty():
		var s: Vector2i = wanted.pop_back()
		if failed.has(s) and now - float(failed[s]) < 60.0:
			continue
		_workers += 1
		busy[s] = true
		_load_slot(s)


func _layer(s: Vector2i) -> int:
	return posmod(s.x, K) + posmod(s.y, K) * K


static func merc(lat: float, lon: float, z: int) -> Vector2:
	var n := 256.0 * pow(2.0, z)
	return Vector2((lon + 180.0) / 360.0 * n, (1.0 - asinh(tan(deg_to_rad(lat))) / PI) / 2.0 * n)


# 区画 1 つ分：必要な地理院タイルを集めて切り出し、層に書き込む
func _load_slot(s: Vector2i) -> void:
	var x0 := s.x * slot
	var z0 := s.y * slot
	var p0 := merc(LAT0 - z0 / M_LAT, LON0 + x0 / M_LON, zoom)                 # 北西の角
	var p1 := merc(LAT0 - (z0 + slot) / M_LAT, LON0 + (x0 + slot) / M_LON, zoom) # 南東の角
	var t0 := Vector2i(floori(p0.x / 256.0), floori(p0.y / 256.0))
	var t1 := Vector2i(floori((p1.x - 0.001) / 256.0), floori((p1.y - 0.001) / 256.0))
	var mosaic := Image.create((t1.x - t0.x + 1) * 256, (t1.y - t0.y + 1) * 256, false, Image.FORMAT_RGB8)
	var ok := true
	for ty in range(t0.y, t1.y + 1):
		for tx in range(t0.x, t1.x + 1):
			var img := await _tile(tx, ty)
			if img == null:
				ok = false
				break
			mosaic.blit_rect(img, Rect2i(0, 0, 256, 256), Vector2i((tx - t0.x) * 256, (ty - t0.y) * 256))
		if not ok:
			break
	busy.erase(s)
	_workers -= 1
	if not ok or material == null:
		failed[s] = Time.get_ticks_msec() / 1000.0
		return
	# 区画の範囲を切り出して PX×PX へ（端数の画素は切り出しを 1 画素広げてから縮めることで、継ぎ目に隙間が出ないように）
	var o := p0 - Vector2(t0 * 256)
	var size := p1 - p0
	var r := Rect2i(floori(o.x), floori(o.y), ceili(o.x + size.x) - floori(o.x), ceili(o.y + size.y) - floori(o.y))
	var crop := mosaic.get_region(r)
	crop.resize(PX, PX, Image.INTERPOLATE_BILINEAR)
	crop.generate_mipmaps()
	# 機体が先へ進んで、この区画がもう窓の外ならやめる
	var h := K / 2
	if s.x < _center.x - h or s.x >= _center.x + K - h or s.y < _center.y - h or s.y >= _center.y + K - h:
		return
	var layer := _layer(s)
	tex.update_layer(crop, layer)
	slot_images.erase(slot_key[layer])
	slot_images[s] = crop
	slot_key[layer] = s
	keys_img.set_pixel(posmod(s.x, K), posmod(s.y, K), Color(float(s.x), float(s.y), 0.0))
	_keys_dirty = true
	loaded_count += 1


# 地理院タイル 1 枚（メモリ → user://gsi_cache → ネットの順）。取れなければ null
func _tile(x: int, y: int) -> Image:
	var key := Vector2i(x, y)
	if tile_mem.has(key):
		return tile_mem[key]
	# ほかの区画が同じタイルを取得中なら、それを待つ
	while _tile_pending.has(key):
		await get_tree().process_frame
	if tile_mem.has(key):
		return tile_mem[key]
	_tile_pending[key] = true
	var img := await _tile_load(x, y)
	_tile_pending.erase(key)
	if img:
		tile_mem[key] = img
		tile_order.append(key)
		if tile_order.size() > 160:
			tile_mem.erase(tile_order.pop_front())
	return img


var _tile_pending := {}
func _tile_load(x: int, y: int) -> Image:
	var path := CACHE + "%d_%d_%d.jpg" % [zoom, x, y]
	var body := PackedByteArray()
	if FileAccess.file_exists(path):
		body = FileAccess.get_file_as_bytes(path)
	elif not offline:
		body = await _download("%s/seamlessphoto/%d/%d/%d.jpg" % [base_url, zoom, x, y])
		if body.size() > 0:
			var f := FileAccess.open(path, FileAccess.WRITE)
			if f:
				f.store_buffer(body)
	if body.size() == 0:
		return null
	var img := Image.new()
	if img.load_jpg_from_buffer(body) != OK:
		return null
	img.convert(Image.FORMAT_RGB8)
	return img


var _net_fail := 0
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
			# つながらないことが続いたら、今回の起動ではもう取りに行かない
			_net_fail += 1
			if _net_fail >= 8:
				offline = true
				push_warning("地理院タイルに接続できないため、機体の周りの高解像度の写真は使いません")
	req.queue_free()
	return body
