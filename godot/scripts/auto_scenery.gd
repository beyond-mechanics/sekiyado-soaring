# 8 km 四方（OSM・PLATEAU から作った本物の家並みがある所）の外に、家と木を自動で並べる。
# 1 km 四方の区画ごとに、土地被覆（ESA WorldCover：市街地 50・樹林 10）と、その区画の航空写真（photo_stream.gd が取得した約 4 m/画素）
# の色から「家の屋根らしい所」「木の茂み」を探して置く。屋根の色・木の色は写真の色。写真がまだ無い区画（通信なしなど）は土地被覆だけで置く。
# 置くのは機体の周り（画質で 1.2〜3.5 km）だけで、頂点の計算は裏のスレッド、描くのは区画・種類ごとの MultiMesh。
class_name AutoScenery
extends Node3D

const CELL := PhotoStream.SLOT
const NONE_KEY := Vector2i(-99999, -99999)

var terrain: Terrain = null
var stream: PhotoStream = null
var buildings: GsiBuildings = null      # 実際の建物の形が取れているときは、家は置かない（木だけ）
var tree_meshes: Array[Mesh] = []      # 広葉樹・針葉樹など（遠く用の軽い形）
var tree_material: ShaderMaterial = null
var bare := 0.0          # 葉を落とした落葉樹の割合（季節）
var twig := false        # 裸木に枝の絵を貼る材質か
var house_mesh: ArrayMesh = null
var house_material: ShaderMaterial = null
var radius := 2500.0
var density := 1.0
var exclude := Rect2()      # 8 km 四方（本物の景観がある）
var region := Rect2()
var cells := {}             # Vector2i → Dictionary {node, task, result, wait}
var _timer := 0.0
var total_houses := 0
var total_trees := 0


func setup(t: Terrain, ps: PhotoStream, sc: Scenery, quality: int) -> void:
	terrain = t
	stream = ps
	radius = [1200.0, 2000.0, 2600.0, 3500.0][quality]
	density = [0.5, 0.75, 1.0, 1.0][quality]
	exclude = Rect2(t.wxmin, t.wzmin, t.wsize, t.wsize)
	region = t.kanto.rect().grow(-3000.0) if t.kanto else Rect2()
	if sc:
		for n in ["proto_1", "proto_3", "proto_5", "proto_7"]:
			if sc.proto_meshes.has(n):
				tree_meshes.append(sc.proto_meshes[n])
		tree_material = sc.tree_material
		var d := Time.get_date_dict_from_system()
		bare = Scenery.bare_fraction(d.month, d.day) if sc.args_season < 0.0 else sc.args_season
		var tw: Variant = tree_material.get_shader_parameter("twig_on") if tree_material else null
		twig = tw != null and float(tw) > 0.5
	house_mesh = _make_house_mesh()
	house_material = ShaderMaterial.new()
	house_material.shader = load("res://shaders/auto_house.gdshader")
	const NEAR := "res://data/near/"
	if quality >= 1 and ResourceLoader.exists(NEAR + "roof_albedo.jpg") and ResourceLoader.exists(NEAR + "wall_albedo.jpg"):
		house_material.set_shader_parameter("roof_tex", load(NEAR + "roof_albedo.jpg"))
		house_material.set_shader_parameter("wall_tex", load(NEAR + "wall_albedo.jpg"))
		house_material.set_shader_parameter("detail_on", 1.0)


# 家の形：1 m 四方・高さ 1 m の箱（底なし）に切妻屋根（棟は x 方向、高さ 0.4）。屋根の頂点は UV.y = 1、壁は UV.x が高さ（0 下〜1 上）
static func _make_house_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var quad := func(a: Vector3, b: Vector3, c: Vector3, d: Vector3, uva: Vector2, uvb: Vector2, uvc: Vector2, uvd: Vector2) -> void:
		var n := (b - a).cross(c - a).normalized()
		if n.dot((a + b + c + d) * 0.25 - Vector3(0.0, 0.6, 0.0)) < 0.0:
			n = -n   # 外向き
		for v in [[a, uva], [b, uvb], [c, uvc], [a, uva], [c, uvc], [d, uvd]]:
			st.set_normal(n)
			st.set_uv(v[1])
			st.add_vertex(v[0])
	var h := 1.0
	var r := 0.4
	var lo := Vector2(0, 0)
	var hi := Vector2(1, 0)
	# 壁（材質は両面描画なので、頂点の並びの向きは気にしない。法線は外向き）
	quad.call(Vector3(-0.5, 0, -0.5), Vector3(-0.5, h, -0.5), Vector3(0.5, h, -0.5), Vector3(0.5, 0, -0.5), lo, hi, hi, lo)
	quad.call(Vector3(0.5, 0, 0.5), Vector3(0.5, h, 0.5), Vector3(-0.5, h, 0.5), Vector3(-0.5, 0, 0.5), lo, hi, hi, lo)
	quad.call(Vector3(0.5, 0, -0.5), Vector3(0.5, h, -0.5), Vector3(0.5, h, 0.5), Vector3(0.5, 0, 0.5), lo, hi, hi, lo)
	quad.call(Vector3(-0.5, 0, 0.5), Vector3(-0.5, h, 0.5), Vector3(-0.5, h, -0.5), Vector3(-0.5, 0, -0.5), lo, hi, hi, lo)
	# 妻壁（三角）
	for sx in [-0.5, 0.5]:
		var a := Vector3(sx, h, -0.5)
		var b := Vector3(sx, h + r, 0.0)
		var c := Vector3(sx, h, 0.5)
		var tri := [a, b, c] if sx > 0.0 else [c, b, a]
		var n := Vector3(signf(sx), 0.0, 0.0)
		for v in tri:
			st.set_normal(n)
			st.set_uv(Vector2(1, 0))
			st.add_vertex(v)
	# 屋根（軒を少し出す）
	var e := 0.08
	var rf := Vector2(0, 1)
	quad.call(Vector3(-0.5 - e, h - 0.04, -0.5 - e), Vector3(0.5 + e, h - 0.04, -0.5 - e), Vector3(0.5 + e, h + r, 0.0), Vector3(-0.5 - e, h + r, 0.0), rf, rf, rf, rf)
	quad.call(Vector3(0.5 + e, h - 0.04, 0.5 + e), Vector3(-0.5 - e, h - 0.04, 0.5 + e), Vector3(-0.5 - e, h + r, 0.0), Vector3(0.5 + e, h + r, 0.0), rf, rf, rf, rf)
	return st.commit()


func _process(dt: float) -> void:
	_collect()
	_timer -= dt
	if _timer > 0.0:
		return
	_timer = 0.5
	var cam := get_viewport().get_camera_3d()
	if cam:
		_update(cam.global_position)


func _update(p: Vector3) -> void:
	var c := Vector2i(floori(p.x / CELL), floori(p.z / CELL))
	var n := ceili(radius / CELL) + 1
	var now := Time.get_ticks_msec() / 1000.0
	var running := 0
	for k in cells:
		if cells[k].task >= 0:
			running += 1
	# 近い順に作る
	var todo := []
	for dz in range(-n, n + 1):
		for dx in range(-n, n + 1):
			var s := Vector2i(c.x + dx, c.y + dz)
			if cells.has(s):
				continue
			var r := Rect2(s.x * CELL, s.y * CELL, CELL, CELL)
			if exclude.encloses(r) or not region.encloses(r):
				continue
			var d := _dist(r, p)
			if d > radius:
				continue
			todo.append([d, s, r])
	todo.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for t in todo:
		if running >= 2:
			break
		var s: Vector2i = t[1]
		# 写真を取得中なら少し待つ（通信なし・失敗なら土地被覆だけで置く）
		var img: Image = null
		if stream and stream.enabled and not stream.offline:
			img = stream.slot_images.get(s)
			if img == null and not stream.failed.has(s):
				continue
		var cell := {"node": null, "task": -1, "result": []}
		cells[s] = cell
		cell.task = WorkerThreadPool.add_task(_generate.bind(cell, s, t[2], img))
		running += 1
	# 遠くなった区画は捨てる
	for k in cells.keys():
		var cell: Dictionary = cells[k]
		var r := Rect2(k.x * CELL, k.y * CELL, CELL, CELL)
		if _dist(r, p) > radius * 1.3 and cell.task < 0:
			if cell.node:
				cell.node.queue_free()
			cells.erase(k)


func _dist(r: Rect2, p: Vector3) -> float:
	var dx := maxf(0.0, maxf(r.position.x - p.x, p.x - r.end.x))
	var dz := maxf(0.0, maxf(r.position.y - p.z, p.z - r.end.y))
	return sqrt(dx * dx + dz * dz)


static func _hash(x: int, z: int, k: int) -> float:
	var h := (x * 374761393 + z * 668265263 + k * 1274126177) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return float(h & 0xffff) / 65536.0


# 置き場所を決める（別スレッド）
func _generate(cell: Dictionary, s: Vector2i, r: Rect2, img: Image) -> void:
	var houses := PackedFloat32Array()   # x, y, z, yaw, w, d, h, wall rgb, roof rgb
	var trees := PackedFloat32Array()    # x, y, z, scale, kind, r, g, b, a
	var step := 9.0 / sqrt(density)
	var n := int(CELL / step)
	var ipx := float(img.get_width()) / CELL if img else 0.0
	for gj in n:
		for gi in n:
			var hx := _hash(s.x * 4096 + gi, s.y * 4096 + gj, 1)
			var hz := _hash(s.x * 4096 + gi, s.y * 4096 + gj, 2)
			var x := r.position.x + (gi + hx) * step
			var z := r.position.y + (gj + hz) * step
			if exclude.has_point(Vector2(x, z)):
				continue
			var lc := terrain.landcover_class_any(x, z)
			if lc == 80 or lc < 0:
				continue
			var col := Color(0.5, 0.5, 0.5)
			var lum := 0.5
			var green := 0.0
			if img:
				col = img.get_pixel(clampi(int((x - r.position.x) * ipx), 0, img.get_width() - 1), clampi(int((z - r.position.y) * ipx), 0, img.get_height() - 1))
				lum = col.r * 0.3 + col.g * 0.59 + col.b * 0.11
				green = col.g - maxf(col.r, col.b)
			var roll := _hash(s.x * 4096 + gi, s.y * 4096 + gj, 3)
			# 木：樹林の分類で暗めの所、または写真で暗い緑の所（屋敷林・社寺林）
			var treeish := (lc == 10 and lum < 0.42) or (green > 0.015 and lum < 0.3)
			if img == null:
				treeish = lc == 10
			if treeish and roll < (0.75 if lc == 10 else 0.5) * density:
				var y := terrain.height(x, z) - 1.0
				var sc := 9.0 + 9.0 * _hash(gi, gj, 7 + s.x)
				# 形：0 広葉樹・1 裸木（冬）・2 針葉樹（暗い樹林）・3 そのほか。落葉の割合は 8 km 四方の中の木と同じ（scenery.gd の季節）
				var kh := _hash(gi, gj, 9 + s.y)
				var kind := 2.0 if (lc == 10 and lum < 0.2) else (3.0 if kh < 0.15 else (1.0 if _hash(gi, gj, 19 + s.x) < bare else 0.0))
				var tc := Color(0.38, 0.42, 0.2) if img == null else Color(col.r * 1.3, col.g * 1.4, col.b * 1.0)   # 既存の木（scenery）と同じ色の付け方
				var ta := 1.0
				if kind == 1.0:
					# 残った枯れ葉の色（scenery.gd と同じ）。a = 0.5 は「裸木」の印で、tree.gdshader が枝の絵を貼る
					var rr := _hash(gi, gj, 23)
					tc = Color.from_hsv(0.07 + rr * 0.04, 0.45 + rr * 0.15, 0.36 + rr * 0.08)
					ta = 0.5 if twig else 1.0
				trees.append_array([x, y, z, sc, kind, tc.r, tc.g, tc.b, ta])
				continue
			if buildings and buildings.active():
				continue
			# 家：市街地の分類で、写真が緑でも暗すぎもしない所（屋根）。間隔を空ける（格子 2 つに 1 つ）
			if lc != 50 or (gi + gj) % 2 == 1:
				continue
			if img and (green > 0.02 or lum < 0.12 or lum > 0.92):
				continue
			if roll > (0.42 if img else 0.3) * density:
				continue
			var w := 7.0 + 5.0 * _hash(gi, gj, 11)
			var d := w * (0.65 + 0.35 * _hash(gi, gj, 12))
			var ht := 4.6 + 1.6 * _hash(gi, gj, 13)   # 軒の高さ（2 階建て）。屋根の高さは軒の 0.4 倍
			if _hash(gi, gj, 14) < 0.03:   # ときどき中層の集合住宅・ビル（横長）
				w *= 3.2
				d *= 1.6
				ht = 10.0 + 14.0 * _hash(gi, gj, 15)
			var yaw := (PI * 0.5 if _hash(gi, gj, 16) < 0.5 else 0.0) + (_hash(gi, gj, 17) - 0.5) * 0.3
			var y2 := terrain.height(x, z) - 1.2
			var roofc := Color(0.35, 0.33, 0.32) if img == null else col
			roofc = roofc.srgb_to_linear()
			# 壁：明るいサイディング・モルタル（白〜ベージュ〜薄い灰色〜茶）
			var wt := _hash(gi, gj, 18)
			var wall := (Color(0.86, 0.84, 0.79) if wt < 0.5 else (Color(0.80, 0.74, 0.64) if wt < 0.75 else (Color(0.70, 0.70, 0.70) if wt < 0.92 else Color(0.55, 0.45, 0.38)))).srgb_to_linear()
			houses.append_array([x, y2, z, yaw, w, d, ht + 1.2, wall.r, wall.g, wall.b, roofc.r, roofc.g, roofc.b])
	cell.result = [houses, trees]


func _collect() -> void:
	for k in cells:
		var cell: Dictionary = cells[k]
		if cell.task >= 0 and WorkerThreadPool.is_task_completed(cell.task):
			WorkerThreadPool.wait_for_task_completion(cell.task)
			cell.task = -1
			if cell.result.size() == 2:
				cell.node = _make_nodes(k, cell.result[0], cell.result[1])
				add_child(cell.node)
			cell.result = []


func _make_nodes(s: Vector2i, houses: PackedFloat32Array, trees: PackedFloat32Array) -> Node3D:
	var root := Node3D.new()
	root.name = "自動_%d_%d" % [s.x, s.y]
	var nh := houses.size() / 13
	if nh > 0:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = house_mesh
		mm.instance_count = nh
		for i in nh:
			var a := i * 13
			var b := Basis(Vector3.UP, houses[a + 3]).scaled(Vector3(houses[a + 4], houses[a + 6], houses[a + 5]))
			mm.set_instance_transform(i, Transform3D(b, Vector3(houses[a], houses[a + 1], houses[a + 2])))
			mm.set_instance_color(i, Color(houses[a + 7], houses[a + 8], houses[a + 9]))
			mm.set_instance_custom_data(i, Color(houses[a + 10], houses[a + 11], houses[a + 12]))
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.material_override = house_material
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
		total_houses += nh
	if not tree_meshes.is_empty():
		var by_kind := {}
		var nt := trees.size() / 9
		for i in nt:
			var kd := mini(int(trees[i * 9 + 4]), tree_meshes.size() - 1)
			if not by_kind.has(kd):
				by_kind[kd] = PackedInt32Array()
			by_kind[kd].append(i)
		for kd in by_kind:
			var ids: PackedInt32Array = by_kind[kd]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.mesh = tree_meshes[kd]
			mm.instance_count = ids.size()
			for k in ids.size():
				var a := ids[k] * 9
				var sc := trees[a + 3]
				var b := Basis(Vector3.UP, _hash(int(trees[a]), int(trees[a + 2]), 5) * TAU).scaled(Vector3(sc * 0.8, sc, sc * 0.8))
				mm.set_instance_transform(k, Transform3D(b, Vector3(trees[a], trees[a + 1], trees[a + 2])))
				mm.set_instance_color(k, Color(trees[a + 5], trees[a + 6], trees[a + 7], trees[a + 8]))
			var mi := MultiMeshInstance3D.new()
			mi.multimesh = mm
			if tree_material:
				mi.material_override = tree_material
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(mi)
			total_trees += ids.size()
	return root


# 終了時：裏で動いている配置の計算を待つ（途中で消すと落ちる）
func _exit_tree() -> void:
	for k in cells:
		if cells[k].task >= 0:
			WorkerThreadPool.wait_for_task_completion(cells[k].task)
			cells[k].task = -1
