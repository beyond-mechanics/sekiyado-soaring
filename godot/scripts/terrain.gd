# 地形：滑走路周辺の詳細地形（航空写真＋DEM5）、約 8 km 四方の広域地形、約 300 km 四方の遠景地形（地球の丸み付き）。
# 高さの補間は src/world/terrain.js の makeHeight（と UE5 版の高さマップ変換ツール）と同じ式なので、
# Electron 版と同じ場所で同じ高さになる（飛行コアの接地判定もこの高さを使う）。
# 座標：x=東, y=上, z=南 [m]、原点は滑走路の中心付近。Godot の座標系そのまま。
class_name Terrain
extends Node3D

const R_EARTH := 6371000.0
const DATA := "res://data/"

# 8 km 四方
var wxmin := 0.0
var wzmin := 0.0
var wsize := 0.0
var wseg := 128
var wh := PackedFloat64Array()
# 滑走路周辺の詳細域
var ring_json := {}   # 滑走路のまわりの約 1 m/画素の写真の範囲（ring.json）。無ければ空
var dxmin := 0.0
var dzmin := 0.0
var dwidth := 0.0
var ddepth := 0.0
var dsegx := 0
var dsegz := 0
var dh := PackedFloat64Array()
var pixel_meters := 1.0
# 遠景（約 300 km 四方）
var far_n := 0
var far_half := 0.0
var far_h := PackedInt32Array()
# 最遠景（遠景の外側、約 800 km 四方。日本アルプス・会津の山々・太平洋の海岸線まで）
var outer_n := 0
var outer_half := 0.0
var outer_h := PackedInt32Array()
const FAR_BLEND := 6000.0   # 遠景の外周 6 km で最遠景の標高へなめらかにつなぐ
# 関東一円と富士山の詳細地形（約 31 m の標高と航空写真、kanto_terrain.gd）。無ければ null
var kanto: KantoTerrain = null
var far_material: ShaderMaterial = null
const KANTO_BLEND := 4000.0   # 関東の範囲の外周 4 km で遠景の標高へなめらかにつなぐ
# 土地被覆
var landcover := {}
var lc_mid: Image = null
var lc_far: Image = null

var field_elevation := 0.0
var materials: Array[ShaderMaterial] = []
var meta_json := {}
var detail_json := {}
var using_hires := false
var using_hires_dem := false


static func _json(file: String) -> Variant:
	var f := FileAccess.open(DATA + file, FileAccess.READ)
	if f == null:
		push_error("地形データがありません: " + file + "（node godot/tools/sync_data.mjs を実行）")
		return null
	return JSON.parse_string(f.get_as_text())


func load_data() -> void:
	var meta: Dictionary = _json("terrain.json")
	var dem: Dictionary = _json("elevation.json")
	var det: Dictionary = _json("detail.json")
	meta_json = meta
	detail_json = det
	wxmin = meta.xmin
	wzmin = meta.zmin
	wsize = meta.size
	wseg = int(dem.segments)
	wh = PackedFloat64Array(dem.heights)
	dxmin = det.xmin
	dzmin = det.zmin
	dwidth = det.width
	ddepth = det.depth
	dsegx = int(det.segx)
	dsegz = int(det.segz)
	dh = PackedFloat64Array(det.heights)
	# メニューから取得した DEM5A（約 4 m 間隔）があれば、詳細域の標高をそれに置き換える（飛行の計算も同じ地面を使う）
	var hd := HiresPhoto.dem()
	if hd.size() > 0:
		dsegx = hd.segx
		dsegz = hd.segz
		dh = hd.heights
		using_hires_dem = true
	pixel_meters = det.get("pixelMeters", 1.0)
	# 遠景：先頭 16 バイト（N:uint32, half:float32, 予備）＋ int16 の (N+1)² 点
	var fb := FileAccess.get_file_as_bytes(DATA + "far_dem.bin")
	if fb.size() > 16:
		far_n = fb.decode_u32(0)
		far_half = fb.decode_float(4)
		var cnt := (far_n + 1) * (far_n + 1)
		far_h.resize(cnt)
		for i in cnt:
			far_h[i] = fb.decode_s16(16 + i * 2)
	var ob := FileAccess.get_file_as_bytes(DATA + "outer_dem.bin")
	if ob.size() > 16:
		outer_n = ob.decode_u32(0)
		outer_half = ob.decode_float(4)
		var cnt := (outer_n + 1) * (outer_n + 1)
		outer_h.resize(cnt)
		for i in cnt:
			outer_h[i] = ob.decode_s16(16 + i * 2)
	if KantoTerrain.available():
		kanto = KantoTerrain.new()
		kanto.name = "関東"
		if not kanto.load_data():
			kanto = null
	var lc = _json("landcover.json")
	if lc is Dictionary:
		landcover = lc
		lc_mid = (load(DATA + "landcover_mid.png") as Texture2D).get_image()
		if lc_mid.is_compressed():
			lc_mid.decompress()
		lc_far = (load(DATA + "landcover_far.png") as Texture2D).get_image()
		if lc_far.is_compressed():
			lc_far.decompress()
	field_elevation = height(0.0, 0.0)


func _sample(h: PackedFloat64Array, xmin: float, zmin: float, width: float, depth: float, nx: int, nz: int, x: float, z: float) -> float:
	var u := maxf(0.0, minf(nx - 1e-7, (x - xmin) / width * nx))
	var v := maxf(0.0, minf(nz - 1e-7, (z - zmin) / depth * nz))
	var i := int(u)
	var j := int(v)
	var a := u - i
	var b := v - j
	var n := nx + 1
	return (h[j * n + i] * (1.0 - a) + h[j * n + i + 1] * a) * (1.0 - b) + (h[(j + 1) * n + i] * (1.0 - a) + h[(j + 1) * n + i + 1] * a) * b


static func _grid_sample(h: PackedInt32Array, N: int, half: float, x: float, z: float) -> float:
	var u := (x + half) / (2.0 * half) * N
	var v := (z + half) / (2.0 * half) * N
	var i := clampi(int(floorf(u)), 0, N - 1)
	var j := clampi(int(floorf(v)), 0, N - 1)
	var a := clampf(u - i, 0.0, 1.0)
	var b := clampf(v - j, 0.0, 1.0)
	var n := N + 1
	return (h[j * n + i] * (1.0 - a) + h[j * n + i + 1] * a) * (1.0 - b) + (h[(j + 1) * n + i] * (1.0 - a) + h[(j + 1) * n + i + 1] * a) * b


func _far_sample(x: float, z: float) -> float:
	if kanto:
		var kh := kanto.height(x, z)
		if not is_nan(kh):
			var r := kanto.rect()
			var edge := minf(minf(x - r.position.x, r.end.x - x), minf(z - r.position.y, r.end.y - z))
			if edge >= KANTO_BLEND:
				return kh
			return lerpf(_far_sample_coarse(x, z), kh, edge / KANTO_BLEND)
	return _far_sample_coarse(x, z)


func _far_sample_coarse(x: float, z: float) -> float:
	if far_n == 0:
		return field_elevation
	var edge := far_half - maxf(absf(x), absf(z))
	if outer_n == 0 or edge >= FAR_BLEND:
		return _grid_sample(far_h, far_n, far_half, x, z)
	var o := _grid_sample(outer_h, outer_n, outer_half, x, z)
	if edge <= 0.0:
		return o
	return lerpf(o, _grid_sample(far_h, far_n, far_half, x, z), edge / FAR_BLEND)


# 地面の標高 [m]（terrain.js の makeHeight と同じ）
func height(x: float, z: float) -> float:
	if x < wxmin or x > wxmin + wsize or z < wzmin or z > wzmin + wsize:
		return _far_sample(x, z) - (x * x + z * z) / (2.0 * R_EARTH)
	var low := _sample(wh, wxmin, wzmin, wsize, wsize, wseg, wseg, x, z)
	var edge := minf(minf(x - dxmin, dxmin + dwidth - x), minf(z - dzmin, dzmin + ddepth - z))
	if edge <= 0.0:
		return low
	var mix := minf(1.0, edge / (wsize / wseg))
	return low + (_sample(dh, dxmin, dzmin, dwidth, ddepth, dsegx, dsegz, x, z) - low) * mix


# 土地被覆の分類（ESA WorldCover のコード、10=樹林 … 80=水面）。データが無ければ 0
func landcover_class(x: float, z: float) -> int:
	if lc_mid == null:
		return 0
	var g: Dictionary = landcover.grids.mid
	var N := int(g.N)
	var half: float = g.half
	var i := int(floorf((x + half) / (2.0 * half / N)))
	var j := int(floorf((z + half) / (2.0 * half / N)))
	if i < 0 or j < 0 or i >= N or j >= N:
		return -1
	return int(round(lc_mid.get_pixel(i, j).r * 255.0))


# 土地被覆の分類（50 km 四方の外は約 150 m 格子の遠景用で）。範囲外は -1
func landcover_class_any(x: float, z: float) -> int:
	var c := landcover_class(x, z)
	if c >= 0 or lc_far == null:
		return c
	var g: Dictionary = landcover.grids.far
	var N := int(g.N)
	var half: float = g.half
	var i := int(floorf((x + half) / (2.0 * half / N)))
	var j := int(floorf((z + half) / (2.0 * half / N)))
	if i < 0 or j < 0 or i >= N or j >= N:
		return -1
	return int(round(lc_far.get_pixel(i, j).r * 255.0))


# 雲の影マップを地面のシェーダーへ渡す
func set_cloud_shadow(tex: Texture2D, rect: Vector3) -> void:
	for m in materials:
		m.set_shader_parameter("cloud_shadow", tex)
		m.set_shader_parameter("cloud_rect", rect)
		m.set_shader_parameter("cloud_shadow_on", 1.0)


# ---------------- メッシュ ----------------

func build(quality: int) -> void:
	var pbr := _load_ground_detail() if quality >= 1 else {}
	var hires := HiresPhoto.info()
	var photo_mat := func(tex_file: String) -> ShaderMaterial:
		var m := ShaderMaterial.new()
		m.shader = load("res://shaders/ground.gdshader")
		var tex: Texture2D = load(DATA + tex_file)
		# アプリの中で取得した高解像度の写真（hires_photo.gd）があれば置き換える。軽量では詳細域だけは同梱のまま（メモリ節約）
		if hires.size() > 0 and tex_file != "terrain_ring.jpg":
			var kind := "detail" if tex_file == "terrain_detail.jpg" else "wide"
			var ht: Texture2D = HiresPhoto.texture(kind) if (kind == "wide" or quality >= 1) else null
			if ht:
				tex = ht
				using_hires = true
				var lv: Dictionary = hires.get("levels", {})
				if lv.has("lo"):
					var l := Color(lv.lo[0], lv.lo[1], lv.lo[2]).srgb_to_linear()
					m.set_shader_parameter("photo_lo", Vector3(l.r, l.g, l.b))
					var h := Color(lv.hi[0], lv.hi[1], lv.hi[2]).srgb_to_linear()
					m.set_shader_parameter("photo_hi", Vector3(h.r, h.g, h.b))
		m.set_shader_parameter("photo", tex)
		m.set_shader_parameter("photo_texel", Vector2(1.0 / tex.get_width(), 1.0 / tex.get_height()))
		# 森の立体化（画質「高」以上）：写真の UV と m の比、土地被覆（樹林だけに効かせる）
		var detail := tex_file == "terrain_detail.jpg"
		var uvpm := Vector2(1.0 / dwidth, 1.0 / ddepth) if detail else Vector2(1.0 / wsize, 1.0 / wsize)
		if tex_file == "terrain_ring.jpg":
			uvpm = Vector2(1.0 / float(ring_json.width), 1.0 / float(ring_json.depth))
		m.set_shader_parameter("uv_per_m", uvpm)
		m.set_shader_parameter("forest_steps", 0 if quality < 2 else (12 if quality == 2 else 16))
		if landcover.has("grids"):
			m.set_shader_parameter("lc_mid", load(DATA + "landcover_mid.png"))
			m.set_shader_parameter("lc_half", float(landcover.grids.mid.half))
			m.set_shader_parameter("lc_on", 1.0)
		m.set_shader_parameter("relief", 1.0 if quality >= 1 else 0.0)
		m.set_shader_parameter("grain", _grain_texture())
		if pbr.size() > 0:
			for k in pbr:
				m.set_shader_parameter(k, pbr[k])
			m.set_shader_parameter("pbr_on", 1.0)
		materials.append(m)
		return m
	# 詳細域（航空写真 約 1 m/画素）
	add_child(_grid_mesh("詳細地形", dxmin, dzmin, dwidth, ddepth, dsegx, dsegz, photo_mat.call("terrain_detail.jpg"), Rect2()))
	# 滑走路のまわり（場周経路・最終進入、約 1 m/画素、tools/fetch_gsi_ring.py）。8 km 四方のマス目にそろえた範囲に貼り、詳細域はくり抜く
	var wide_hole := Rect2(dxmin, dzmin, dwidth, ddepth)
	ring_json = _json("ring.json") if ResourceLoader.exists(DATA + "terrain_ring.jpg") else {}
	if ring_json.has("width"):
		var cell := wsize / wseg
		var i0 := ceili((float(ring_json.xmin) - wxmin) / cell - 0.001)
		var i1 := floori((float(ring_json.xmin) + float(ring_json.width) - wxmin) / cell + 0.001)
		var j0 := ceili((float(ring_json.zmin) - wzmin) / cell - 0.001)
		var j1 := floori((float(ring_json.zmin) + float(ring_json.depth) - wzmin) / cell + 0.001)
		var r := Rect2(wxmin + i0 * cell, wzmin + j0 * cell, (i1 - i0) * cell, (j1 - j0) * cell)
		var uvr := Rect2((r.position.x - float(ring_json.xmin)) / float(ring_json.width), (r.position.y - float(ring_json.zmin)) / float(ring_json.depth),
			r.size.x / float(ring_json.width), r.size.y / float(ring_json.depth))
		add_child(_grid_mesh("周辺地形", r.position.x, r.position.y, r.size.x, r.size.y, i1 - i0, j1 - j0, photo_mat.call("terrain_ring.jpg"), wide_hole, false, Rect2(), 3.0, uvr))
		wide_hole = r
	# 8 km 四方（詳細域・周辺はくり抜く）
	add_child(_grid_mesh("広域地形", wxmin, wzmin, wsize, wsize, wseg, wseg, photo_mat.call("terrain_wide.jpg"), wide_hole))
	# 遠景（300 km 四方、8 km 四方はくり抜く）
	if far_n > 0:
		var step := 3 if quality == 0 else (2 if quality == 1 else 1)   # 画質「高」以上は約 390 m 間隔（筑波山などの形がなめらかに）
		if kanto:
			step = 4 if quality == 0 else 2   # 関東の外側（100 km 以上先）だけなので粗くてよい
		var segs := far_n / step
		var m := ShaderMaterial.new()
		far_material = m
		m.shader = load("res://shaders/far.gdshader")
		materials.append(m)
		# アプリの中で取得した約 50 km 四方の写真（hires_photo.gd）があれば、その範囲は写真で描く
		var mid: Texture2D = HiresPhoto.texture("mid") if hires.has("mid") else null
		var mid_info: Dictionary = hires.get("mid", {})
		if mid == null and ResourceLoader.exists(DATA + "terrain_mid.jpg"):
			# 同梱の遠景写真（GitHub Actions の fetch-gsi-mid.yml で取得、霞の補正は焼き込み済み）
			mid = load(DATA + "terrain_mid.jpg")
			var mj = _json("terrain_mid.json")
			mid_info = mj if mj is Dictionary else {"rect": [-25000.0, -25000.0, 50000.0]}
			hires = {}   # 下の霞の補正（levels）は掛けない
		if mid:
			var r: Array = mid_info.rect
			m.set_shader_parameter("mid_photo", mid)
			m.set_shader_parameter("mid_rect", Vector3(r[0], r[1], 1.0 / float(r[2])))
			m.set_shader_parameter("mid_on", 1.0)
			var lv: Dictionary = hires.get("levels", {})
			if lv.has("lo"):
				var l := Color(lv.lo[0], lv.lo[1], lv.lo[2]).srgb_to_linear()
				m.set_shader_parameter("photo_lo", Vector3(l.r, l.g, l.b))
				var h := Color(lv.hi[0], lv.hi[1], lv.hi[2]).srgb_to_linear()
				m.set_shader_parameter("photo_hi", Vector3(h.r, h.g, h.b))
		if landcover.has("grids"):
			m.set_shader_parameter("lc_mid", load(DATA + "landcover_mid.png"))
			m.set_shader_parameter("lc_far", load(DATA + "landcover_far.png"))
			m.set_shader_parameter("lc_half", Vector2(landcover.grids.mid.half, landcover.grids.far.half))
			var pal: Dictionary = landcover.get("palette", {})
			for c in pal:
				var col: Array = pal[c].color
				m.set_shader_parameter("c" + str(c), Color8(int(col[0]), int(col[1]), int(col[2])).srgb_to_linear())
		var far_hole := Rect2(wxmin + 60.0, wzmin + 60.0, wsize - 120.0, wsize - 120.0)
		var far_lower := Rect2()
		var far_drop := 3.0
		if kanto:
			# 関東の範囲は kanto_terrain.gd が細かく描くので、遠景はその外側だけ（重なる縁は関東の地形の下に潜らせる）
			far_hole = kanto.rect().grow(-1500.0)
			far_lower = kanto.rect()
			far_drop = 30.0
			_setup_kanto_material(m)
		var mi := _grid_mesh("遠景", -far_half, -far_half, 2.0 * far_half, 2.0 * far_half, segs, segs, m, far_hole, true, far_lower, far_drop)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		if kanto:
			kanto.setup(self, m, quality)
			add_child(kanto)
			kanto.prime(Vector3(0.0, field_elevation + 300.0, 0.0))
		# 最遠景（約 800 km 四方、遠景はくり抜く。重なる縁は遠景の下に潜らせる）
		if outer_n > 0:
			m.set_shader_parameter("outer_on", 1.0)
			var osegs := outer_n / (2 if quality == 0 else 1)
			var inner := Rect2(-far_half, -far_half, 2.0 * far_half, 2.0 * far_half)
			var oi := _grid_mesh("最遠景", -outer_half, -outer_half, 2.0 * outer_half, 2.0 * outer_half, osegs, osegs, m, inner.grow(-3000.0), true, inner, 40.0)
			oi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(oi)


# 関東の航空写真（Texture2DArray、タイルごとに 1 層）を遠景のシェーダーへ
func _setup_kanto_material(m: ShaderMaterial) -> void:
	var path := KantoTerrain.DIR + "kanto_photo.jpg"
	if not ResourceLoader.exists(path):
		return
	var arr: TextureLayered = load(path)
	if arr == null or arr.get_layers() != kanto.cols * kanto.rows:
		push_warning("関東の写真の層の数が合いません")
		return
	m.set_shader_parameter("kanto_photo", arr)
	m.set_shader_parameter("kanto_grid", Vector4(kanto.x0, kanto.z0, 1.0 / kanto.tile, 0.0))
	m.set_shader_parameter("kanto_dim", Vector2(kanto.cols, kanto.rows))
	m.set_shader_parameter("kanto_on", 1.0)


# 格子状のメッシュ。hole の中に収まる三角形は作らない。far=true なら遠景（8 km 四方の縁を少し下げて重なりを隠す）
func _grid_mesh(name_: String, xmin: float, zmin: float, width: float, depth: float, nx: int, nz: int, mat: Material, hole: Rect2, far := false, lower_rect := Rect2(), lower := 3.0, uv_rect := Rect2(0, 0, 1, 1)) -> MeshInstance3D:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var normals := PackedVector3Array()
	var n := nx + 1
	verts.resize(n * (nz + 1))
	uvs.resize(verts.size())
	normals.resize(verts.size())
	var hgrid := PackedFloat32Array()
	hgrid.resize(verts.size())
	var wide_rect := lower_rect if lower_rect.size.x > 0.0 else Rect2(wxmin, wzmin, wsize, wsize)
	for j in nz + 1:
		var z := zmin + depth * j / nz
		for i in n:
			var x := xmin + width * i / nx
			var h := height(x, z)
			if far and wide_rect.has_point(Vector2(x, z)):
				h -= lower
			hgrid[j * n + i] = h
			verts[j * n + i] = Vector3(x, h, z)
			uvs[j * n + i] = uv_rect.position + uv_rect.size * Vector2(float(i) / nx, float(j) / nz)
	var dx := width / nx
	var dz := depth / nz
	for j in nz + 1:
		for i in n:
			var hl := hgrid[j * n + maxi(i - 1, 0)]
			var hr := hgrid[j * n + mini(i + 1, nx)]
			var hu := hgrid[maxi(j - 1, 0) * n + i]
			var hd := hgrid[mini(j + 1, nz) * n + i]
			normals[j * n + i] = Vector3((hl - hr) / (dx * (mini(i + 1, nx) - maxi(i - 1, 0))), 1.0, (hu - hd) / (dz * (mini(j + 1, nz) - maxi(j - 1, 0)))).normalized()
	var idx := PackedInt32Array()
	var use_hole := hole.size.x > 0.0
	for j in nz:
		for i in nx:
			var a := j * n + i
			if use_hole:
				var cx := xmin + width * (i + 0.5) / nx
				var cz := zmin + depth * (j + 0.5) / nz
				if far:
					# 遠景はセルの 4 隅すべてが穴の中なら作らない（縁は 8 km 四方の下に潜らせる）
					if hole.has_point(Vector2(xmin + width * i / nx, zmin + depth * j / nz)) and hole.has_point(Vector2(xmin + width * (i + 1) / nx, zmin + depth * (j + 1) / nz)):
						continue
				elif hole.has_point(Vector2(cx, cz)):
					continue
			# 上から見て時計回り（Godot の表面の向き）
			idx.append_array([a, a + 1, a + n, a + 1, a + n + 1, a + n])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = normals
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.name = name_
	mi.mesh = mesh
	mi.extra_cull_margin = 50.0
	return mi


# 近くで見たときの草地のざらつき（手続き生成のノイズ）
var _grain: NoiseTexture2D = null
# 地面の近くの質感：写真ベースの素材（CC0）を、OSM から作った素材マスクと航空写真の緑で塗り分ける。
# 色は航空写真のまま、素材は「明るさのゆらぎ」と凹凸だけを足す（src/world/ground.js と同じ考え方）。
# 芝・枯れ草・畑の土は近景用の写真素材（data/near、ambientCG・Poly Haven）、舗装は data/pbr（Poly Haven）。出典は各フォルダの CREDITS.json
const NEAR := "res://data/near/"
func _load_ground_detail() -> Dictionary:
	var u := {}
	var files := {
		"grass": [NEAR + "grass_albedo.jpg", NEAR + "grass_normal.jpg", DATA + "pbr/grass_albedo.jpg", DATA + "pbr/grass_normal.jpg"],
		"soil": [NEAR + "field_albedo.jpg", NEAR + "field_normal.jpg", DATA + "pbr/soil_albedo.jpg", DATA + "pbr/soil_normal.jpg"],
		"asphalt": [DATA + "pbr/asphalt_albedo.jpg", DATA + "pbr/asphalt_normal.jpg"],
	}
	for k in files:
		var f: Array = files[k]
		var i := 0 if ResourceLoader.exists(f[0]) else 2
		var a: Texture2D = load(f[i])
		var n: Texture2D = load(f[i + 1])
		if a == null or n == null:
			return {}
		u["pbr_%s" % k] = a
		u["pbr_%s_n" % k] = n
	if ResourceLoader.exists(NEAR + "dry_albedo.jpg"):
		u["pbr_dry"] = load(NEAR + "dry_albedo.jpg")
		u["pbr_dry_on"] = 1.0
	var info: Variant = _json("scenery/instances.json")
	var mask: Texture2D = load(DATA + "scenery/ground_mask.png") if ResourceLoader.exists(DATA + "scenery/ground_mask.png") else null
	if mask and info is Dictionary and info.has("mask_rect"):
		var r: Array = info.mask_rect
		u["pbr_mask"] = mask
		u["pbr_mask_rect"] = Vector4(r[0], r[1], 1.0 / r[2], 1.0 / r[3])
		u["pbr_mask_on"] = 1.0
	# 滑走路の芝刈りの縞（刈った向きで明暗が交互に。関宿の実写 2026-12）
	u["mow_rwy"] = Vector4(sin(FlightModel.RUNWAY_HEADING), cos(FlightModel.RUNWAY_HEADING), FlightModel.RUNWAY_LENGTH / 2.0 + 60.0, FlightModel.RUNWAY_WIDTH / 2.0 + 15.0)
	u["mow_on"] = 1.0
	return u


func _grain_texture() -> NoiseTexture2D:
	if _grain == null:
		var nz := FastNoiseLite.new()
		nz.noise_type = FastNoiseLite.TYPE_SIMPLEX
		nz.frequency = 0.02
		nz.fractal_octaves = 4
		_grain = NoiseTexture2D.new()
		_grain.width = 512
		_grain.height = 512
		_grain.seamless = true
		_grain.noise = nz
		_grain.generate_mipmaps = true
	return _grain
