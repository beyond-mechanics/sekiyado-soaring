# 関東一円と富士山（東西約 224 km × 南北約 256 km）の詳細地形。
# データは tools/fetch_kanto.py（Actions の fetch-kanto.yml）で国土地理院から取った 32 km 四方のタイル：
#   data/kanto/dem_C_R.bin … 標高（中身は PNG LA8、約 31 m 間隔、0.5 m 刻み）
#   data/kanto/kanto_photo.jpg … 航空写真のアトラス（約 31 m/画素）。Texture2DArray として取り込む（遠景のシェーダーが読む）
# 地形は四分木で、カメラに近い所ほど細かく割る（32 km → 16 → 8 → 4 → 2 km、どの大きさも 1 辺 SEG 区間）。
# メッシュの頂点計算は WorkerThreadPool で裏で行い、出来た所から入れ替える。継ぎ目は「スカート」（縁を下へ垂らす）で隠す。
class_name KantoTerrain
extends Node3D

const DIR := "res://data/kanto/"

var info := {}
var x0 := 0.0
var z0 := 0.0
var tile := 32000.0
var cols := 0
var rows := 0
var dem_n := 1024
var dem_step := 0.5
var dems: Array[PackedByteArray] = []   # タイルごとの (N+1)² 点 × 2 バイト（下位・上位）

var terrain: Terrain = null
var material: Material = null
var seg := 64
var max_level := 4
var split_k := 2.0
var hole := Rect2()        # 8 km 四方（ここは広域地形が描く）
var lower_rect := Rect2()  # 8 km 四方の縁は少し下げて広域地形の下に潜らせる

# 四分木のノード：key = Vector3i(level, ix, iz)
class QNode:
	var key: Vector3i
	var rect: Rect2
	var mesh: MeshInstance3D = null
	var task := -1
	var result: Array = []
	var children: Array = []
	var ymin := 0.0
	var ymax := 0.0

var roots: Array = []
var _pending := 0
var _timer := 0.0
var MAX_TASKS := 3   # 飛行中に裏で同時に作るメッシュの数（描画を止めないよう控えめに）


static func available() -> bool:
	return FileAccess.file_exists(DIR + "kanto.json")


func load_data() -> bool:
	var f := FileAccess.open(DIR + "kanto.json", FileAccess.READ)
	if f == null:
		return false
	info = JSON.parse_string(f.get_as_text())
	x0 = info.x0
	z0 = info.z0
	tile = info.tile
	cols = int(info.cols)
	rows = int(info.rows)
	dem_n = int(info.dem_n)
	dem_step = float(info.get("dem_step", 0.1))
	dems.resize(cols * rows)
	# PNG の読み込みは C++ なので速い。タイルごとに並列で
	var gid := WorkerThreadPool.add_group_task(_load_tile, cols * rows)
	WorkerThreadPool.wait_for_group_task_completion(gid)
	for d in dems:
		if d.size() != (dem_n + 1) * (dem_n + 1) * 2:
			push_error("関東の標高タイルが読めません")
			return false
	return true


func _load_tile(i: int) -> void:
	var c := i % cols
	var r := i / cols
	var buf := FileAccess.get_file_as_bytes(DIR + "dem_%d_%d.bin" % [c, r])
	var img := Image.new()
	if buf.size() == 0 or img.load_png_from_buffer(buf) != OK:
		return
	if img.get_format() != Image.FORMAT_LA8:
		img.convert(Image.FORMAT_LA8)
	dems[i] = img.get_data()


func rect() -> Rect2:
	return Rect2(x0, z0, cols * tile, rows * tile)


func contains(x: float, z: float) -> bool:
	return x >= x0 and z >= z0 and x <= x0 + cols * tile and z <= z0 + rows * tile


# 海抜の標高 [m]（範囲の外は NAN）。双線形補間
func height(x: float, z: float) -> float:
	var fx := (x - x0) / tile
	var fz := (z - z0) / tile
	if fx < 0.0 or fz < 0.0 or fx > cols or fz > rows:
		return NAN
	var c := mini(int(fx), cols - 1)
	var r := mini(int(fz), rows - 1)
	var d: PackedByteArray = dems[r * cols + c]
	var u := clampf((fx - c) * dem_n, 0.0, dem_n - 1e-4)
	var v := clampf((fz - r) * dem_n, 0.0, dem_n - 1e-4)
	var i := int(u)
	var j := int(v)
	var a := u - i
	var b := v - j
	var n := dem_n + 1
	var k := (j * n + i) * 2
	var h00 := d.decode_u16(k)
	var h10 := d.decode_u16(k + 2)
	var h01 := d.decode_u16(k + n * 2)
	var h11 := d.decode_u16(k + n * 2 + 2)
	return ((h00 * (1.0 - a) + h10 * a) * (1.0 - b) + (h01 * (1.0 - a) + h11 * a) * b) * dem_step - 100.0


# 画質：0 軽量 … 3 最高
func setup(t: Terrain, mat: Material, quality: int) -> void:
	terrain = t
	material = mat
	# ノードの 1 辺の区間数・最も細かい段（3 = 4 km、4 = 2 km 四方）・割る距離（ノードの大きさの何倍より近いと割るか）。
	# 画面上の格子の細かさは おおよそ 1 / (split_k × seg) ラジアン、三角形の数は (split_k × seg)² に比例する
	seg = [32, 48, 64, 64][quality]
	max_level = [3, 3, 4, 4][quality]
	split_k = [1.2, 1.2, 1.1, 1.4][quality]
	hole = Rect2(t.wxmin + 60.0, t.wzmin + 60.0, t.wsize - 120.0, t.wsize - 120.0)
	lower_rect = Rect2(t.wxmin, t.wzmin, t.wsize, t.wsize)
	for r in rows:
		for c in cols:
			var q := QNode.new()
			q.key = Vector3i(0, c, r)
			q.rect = Rect2(x0 + c * tile, z0 + r * tile, tile, tile)
			roots.append(q)


# 最初の 1 枚目から地形が出ているよう、指定の位置で必要なメッシュを作り終えるまで待つ
func prime(cam: Vector3) -> void:
	var limit := MAX_TASKS
	MAX_TASKS = maxi(4, OS.get_processor_count())
	for i in 400:
		_update(cam)
		if _pending == 0:
			break
		_collect(true)
	MAX_TASKS = limit
	_update(cam)
	print_stats()


func print_stats() -> void:
	var lv := {}
	for q in _all_nodes():
		if q.mesh and q.mesh.visible:
			lv[q.key.x] = lv.get(q.key.x, 0) + 1
	print("kanto nodes by level: ", lv)


func _process(dt: float) -> void:
	_collect()
	_timer -= dt
	if _timer > 0.0:
		return
	_timer = 0.2
	var cam := get_viewport().get_camera_3d()
	if cam:
		_update(cam.global_position)


func _all_nodes() -> Array:
	var out := []
	var st := roots.duplicate()
	while st.size() > 0:
		var q: QNode = st.pop_back()
		out.append(q)
		st.append_array(q.children)
	return out


func _dist(q: QNode, cam: Vector3) -> float:
	var dx := maxf(0.0, maxf(q.rect.position.x - cam.x, cam.x - q.rect.end.x))
	var dz := maxf(0.0, maxf(q.rect.position.y - cam.z, cam.z - q.rect.end.y))
	var dy := maxf(0.0, cam.y - q.ymax) if q.mesh else 0.0
	return sqrt(dx * dx + dz * dz + dy * dy)


func _update(cam: Vector3) -> void:
	_pending = 0
	for q in roots:
		_visit(q, cam)


# ノードの範囲が描けている（自分か子孫で覆えている）なら true
func _visit(q: QNode, cam: Vector3) -> bool:
	var size := q.rect.size.x
	var d := _dist(q, cam)
	var want_split := q.key.x < max_level and d < split_k * size
	# 8 km 四方の中にすっぽり入るノードは描かない（広域地形が描く）
	if hole.encloses(q.rect):
		_free_children(q)
		if q.mesh:
			q.mesh.visible = false
		return true
	if want_split or (q.children.size() > 0 and q.key.x < max_level and d < split_k * size * 1.25):
		if q.children.is_empty():
			var h := size * 0.5
			for k in 4:
				var ch := QNode.new()
				ch.key = Vector3i(q.key.x + 1, q.key.y * 2 + (k & 1), q.key.z * 2 + (k >> 1))
				ch.rect = Rect2(q.rect.position + Vector2((k & 1) * h, (k >> 1) * h), Vector2(h, h))
				q.children.append(ch)
		var all := true
		for ch in q.children:
			if not _visit(ch, cam):
				all = false
		if all:
			if q.mesh:
				q.mesh.visible = false
			return true
		# 子がそろうまでは自分を描く（子は隠す）
		for ch in q.children:
			_hide(ch)
		return _show(q)
	_free_children(q)
	return _show(q)


func _show(q: QNode) -> bool:
	if q.mesh:
		q.mesh.visible = true
		return true
	_request(q)
	return false


func _hide(q: QNode) -> void:
	if q.mesh:
		q.mesh.visible = false
	for ch in q.children:
		_hide(ch)


func _free_children(q: QNode) -> void:
	for ch in q.children:
		_free_children(ch)
		if ch.mesh:
			ch.mesh.queue_free()
			ch.mesh = null
		if ch.task >= 0:
			WorkerThreadPool.wait_for_task_completion(ch.task)
			ch.task = -1
	q.children.clear()


func _request(q: QNode) -> void:
	_pending += 1
	if q.task >= 0:
		return
	var running := 0
	for n in _all_nodes():
		if n.task >= 0:
			running += 1
	if running >= MAX_TASKS:
		return
	q.task = WorkerThreadPool.add_task(_build_arrays.bind(q))


func _collect(block := false) -> void:
	for q in _all_nodes():
		if q.task >= 0 and (block or WorkerThreadPool.is_task_completed(q.task)):
			WorkerThreadPool.wait_for_task_completion(q.task)
			q.task = -1
			if q.result.size() > 0 and q.mesh == null:
				_make_mesh(q)
			q.result = []


# 頂点の計算（別スレッド）。地形の高さは Terrain.height（関東の標高＋地球の丸み）
func _build_arrays(q: QNode) -> void:
	var n := seg + 1
	var x0_ := q.rect.position.x
	var z0_ := q.rect.position.y
	var size := q.rect.size.x
	var step := size / seg
	var center := Vector3(x0_ + size * 0.5, 0.0, z0_ + size * 0.5)
	# 法線用に 1 マス外側まで高さを取る
	var m := n + 2
	var hg := PackedFloat32Array()
	hg.resize(m * m)
	for j in m:
		var z := z0_ + (j - 1) * step
		for i in m:
			var x := x0_ + (i - 1) * step
			var h := terrain.height(x, z)
			if lower_rect.has_point(Vector2(x, z)):
				h -= 3.0
			hg[j * m + i] = h
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	verts.resize(n * n + 4 * n)
	normals.resize(verts.size())
	var ymin := INF
	var ymax := -INF
	for j in n:
		for i in n:
			var h := hg[(j + 1) * m + i + 1]
			ymin = minf(ymin, h)
			ymax = maxf(ymax, h)
			verts[j * n + i] = Vector3(x0_ + i * step - center.x, h, z0_ + j * step - center.z)
			var hl := hg[(j + 1) * m + i]
			var hr := hg[(j + 1) * m + i + 2]
			var hu := hg[j * m + i + 1]
			var hd := hg[(j + 2) * m + i + 1]
			normals[j * n + i] = Vector3((hl - hr) / (2.0 * step), 1.0, (hu - hd) / (2.0 * step)).normalized()
	# スカート：外周の頂点を下へ垂らした複製（隣のノードと細かさが違っても隙間が見えない）
	var drop := maxf(8.0, step * 0.6)
	var border := []
	for i in n:
		border.append(i)                     # 北
	for j in n:
		border.append(j * n + seg)           # 東
	for i in n:
		border.append(seg * n + seg - i)     # 南
	for j in n:
		border.append((seg - j) * n)         # 西
	var base := n * n
	for k in border.size():
		var v: Vector3 = verts[border[k]]
		verts[base + k] = Vector3(v.x, v.y - drop, v.z)
		normals[base + k] = normals[border[k]]
	var idx := PackedInt32Array()
	var use_hole := hole.intersects(q.rect)
	for j in seg:
		for i in seg:
			if use_hole and hole.has_point(Vector2(x0_ + i * step, z0_ + j * step)) and hole.has_point(Vector2(x0_ + (i + 1) * step, z0_ + (j + 1) * step)):
				continue
			var a := j * n + i
			idx.append_array([a, a + 1, a + n, a + 1, a + n + 1, a + n])
	# スカートの帯（外周を一周。外から見て表になる向きと内から見て表になる向き、どちらも張る）
	for k in border.size():
		if k % n == n - 1:
			continue
		var t0: int = border[k]
		var t1: int = border[k + 1]
		var b0 := base + k
		var b1 := base + k + 1
		idx.append_array([t0, b0, t1, t1, b0, b1, t0, t1, b0, t1, b1, b0])
	q.ymin = ymin
	q.ymax = ymax
	q.result = [verts, normals, idx, center]


func _make_mesh(q: QNode) -> void:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = q.result[0]
	arr[Mesh.ARRAY_NORMAL] = q.result[1]
	arr[Mesh.ARRAY_INDEX] = q.result[2]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, material)
	if OS.get_environment("KDEBUG") == "1":
		var sm := StandardMaterial3D.new()
		sm.albedo_color = Color(0.2, 0.6, 0.2)
		mesh.surface_set_material(0, sm)
	var mi := MeshInstance3D.new()
	mi.name = "関東_%d_%d_%d" % [q.key.x, q.key.y, q.key.z]
	mi.mesh = mesh
	mi.position = q.result[3]
	mi.extra_cull_margin = 50.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visible = false
	add_child(mi)
	q.mesh = mi


# 終了時：裏で動いているメッシュ作りを待つ（途中で消すと落ちる）
func _exit_tree() -> void:
	for q in _all_nodes():
		if q.task >= 0:
			WorkerThreadPool.wait_for_task_completion(q.task)
			q.task = -1
