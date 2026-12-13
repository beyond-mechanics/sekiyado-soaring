# 景観：建物（OSM 約 15,000 棟）・樹木・ヨシ・送電線・橋・目印。
# 形と配置は Electron 版と同じ生成コード（src/world）で作り、godot/tools/bake_scenery.mjs で書き出したもの：
#   data/scenery/static.glb    … 建物・橋・送電線など（1 km 四方ごとにまとまったメッシュ）
#   data/scenery/protos.glb    … 樹木・ヨシなどの形（種類・近く用／遠く用ごとに 1 つ）
#   data/scenery/instances.*   … それぞれの置き場所と色（Godot では MultiMesh で描く）
class_name Scenery
extends Node3D

const DIR := "res://data/scenery/"
const CELL := 1000.0

var tree_material: ShaderMaterial
var water_material: ShaderMaterial
var reed_materials: Array[ShaderMaterial] = []
var info := {}
var building_material: ShaderMaterial = null   # 窓付きの建物の材質（gsi_buildings.gd も使う）
var proto_meshes := {}   # 樹木などの形（名前 → Mesh）。auto_scenery.gd が 8 km 四方の外の木にも使う
# 撮影・確認用：--bare=0..1 で葉を落とした木の割合を日付によらず決める（負なら今日の日付から）
var args_season := -1.0


func build(quality: int) -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--bare="):
			args_season = float(a.substr(7))
	var f := FileAccess.open(DIR + "instances.json", FileAccess.READ)
	if f == null:
		push_warning("景観データがありません（node godot/tools/bake_scenery.mjs）")
		return
	info = JSON.parse_string(f.get_as_text())
	_build_static(quality)
	_build_instances(quality)


# 建物など：距離で消す（遠くは航空写真の模様で十分）
func _build_static(quality: int) -> void:
	var sc: PackedScene = load(DIR + "static.glb")
	if sc == null:
		return
	var root := sc.instantiate()
	root.name = "Static"
	add_child(root)
	var bld_range: float = [3000.0, 5500.0, 8000.0, 9000.0][quality]
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var nm := String(mi.name)
		mi.visibility_range_end = 30000.0 if nm.begins_with("infra") else bld_range
		mi.visibility_range_end_margin = 300.0
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF if quality > 0 else GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if quality > 0 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_fix_materials(mi.mesh, quality if nm.begins_with("scenery") else -1)


# glTF の頂点色（屋根の色は航空写真から取ってある）を色として使い、透明な葉・ヨシは切り抜きにする
var _fixed := {}
func _fix_materials(mesh: Mesh, building_quality := -1) -> void:
	if mesh == null:
		return
	for i in mesh.get_surface_count():
		# 送電線（Electron 版では 1 画素の線＋距離で薄くする専用の材質。glTF には白い材質で入る）：
		# そのままだと日に照らされて白・橙に光る帯になるので、暗い灰色で距離とともに消える材質にする
		if mesh is ArrayMesh and (mesh as ArrayMesh).surface_get_primitive_type(i) in [Mesh.PRIMITIVE_LINES, Mesh.PRIMITIVE_LINE_STRIP]:
			mesh.surface_set_material(i, _wire_material())
			continue
		var mat := mesh.surface_get_material(i)
		if not (mat is BaseMaterial3D):
			continue
		var bm0 := mat as BaseMaterial3D
		# 川面（Electron 版では半透明 0.9 の水の材質）：空を映す水のシェーダーに置き換える
		if bm0.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and bm0.albedo_texture == null and absf(bm0.albedo_color.a - 0.9) < 0.02:
			mesh.surface_set_material(i, _water())
			continue
		if not _fixed.has(mat):
			var m := (mat as BaseMaterial3D).duplicate() as BaseMaterial3D
			var arr := mesh.surface_get_arrays(i) if mesh is ArrayMesh else []
			var has_color: bool = arr.size() > Mesh.ARRAY_COLOR and arr[Mesh.ARRAY_COLOR] != null
			m.vertex_color_use_as_albedo = has_color
			m.vertex_color_is_srgb = false
			# 建物の壁（窓のテクスチャ）と屋根（色だけ）：写真素材で瓦・モルタルの質感を足す（画質「標準」以上）
			if building_quality >= 1 and has_color and m.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED:
				var bmat := _building_material(m.albedo_texture)
				if bmat:
					_fixed[mat] = bmat
					mesh.surface_set_material(i, bmat)
					continue
			if m.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA and m.albedo_texture != null:
				m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
				m.alpha_scissor_threshold = 0.4
				m.cull_mode = BaseMaterial3D.CULL_DISABLED
			_fixed[mat] = m
		mesh.surface_set_material(i, _fixed[mat])


var _wire_mat: ShaderMaterial = null


func _wire_material() -> ShaderMaterial:
	if _wire_mat:
		return _wire_mat
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode unshaded, depth_draw_never, cull_disabled, shadows_disabled;
uniform vec3 col = vec3(0.045, 0.054, 0.063);
varying float dist;
void vertex() { dist = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz); }
void fragment() {
	// 実物の電線は 2 km 先ではほぼ見えない。1 画素の線が遠くで重なって帯にならないよう距離で消す
	float a = 0.75 * (1.0 - smoothstep(200.0, 1500.0, dist));
	if (a < 0.01) { discard; }
	ALBEDO = col;
	ALPHA = a;
}
"""
	_wire_mat = ShaderMaterial.new()
	_wire_mat.shader = sh
	return _wire_mat


# 建物の材質（shaders/building.gdshader）。素材が無ければ null（従来の材質のまま）
var _bld_tex := {}
func _building_material(windows: Texture2D) -> ShaderMaterial:
	const NEAR := "res://data/near/"
	if not ResourceLoader.exists(NEAR + "roof_albedo.jpg") or not ResourceLoader.exists(NEAR + "wall_albedo.jpg"):
		return null
	if _bld_tex.is_empty():
		for k in ["roof_albedo", "roof_normal", "wall_albedo", "wall_normal"]:
			_bld_tex[k] = load(NEAR + k + ".jpg")
	var sm := ShaderMaterial.new()
	sm.shader = load("res://shaders/building.gdshader")
	sm.set_shader_parameter("roof_tex", _bld_tex.roof_albedo)
	sm.set_shader_parameter("roof_n", _bld_tex.roof_normal)
	sm.set_shader_parameter("wall_tex", _bld_tex.wall_albedo)
	sm.set_shader_parameter("wall_n", _bld_tex.wall_normal)
	sm.set_shader_parameter("windows", windows)
	sm.set_shader_parameter("use_windows", 1.0 if windows else 0.0)
	if windows and building_material == null:
		building_material = sm
	return sm


# 水面の材質：波の法線は継ぎ目のない雑音から作る。岸の透明度は焼いた水域マスク
func _water() -> ShaderMaterial:
	if water_material:
		return water_material
	var sm := ShaderMaterial.new()
	sm.shader = load("res://shaders/water.gdshader")
	for k in ["wave_a", "wave_b"]:
		var nz := FastNoiseLite.new()
		nz.seed = 3 if k == "wave_a" else 11
		nz.frequency = 0.02
		nz.fractal_octaves = 3
		var t := NoiseTexture2D.new()
		t.width = 256
		t.height = 256
		t.seamless = true
		t.as_normal_map = true
		t.bump_strength = 6.0
		t.generate_mipmaps = true
		t.noise = nz
		sm.set_shader_parameter(k, t)
	if ResourceLoader.exists(DIR + "water_mask.png") and info.has("mask_rect"):
		var r: Array = info.mask_rect
		sm.set_shader_parameter("water_mask", load(DIR + "water_mask.png"))
		sm.set_shader_parameter("mask_rect", Vector3(r[0], r[1], 1.0 / r[2]))
		sm.set_shader_parameter("mask_on", 1.0)
	water_material = sm
	return sm


# 樹木など：形ごと・1 km 四方ごとに MultiMesh。近く用と遠く用は距離で切り替える
func _build_instances(quality: int) -> void:
	var sc: PackedScene = load(DIR + "protos.glb")
	if sc == null:
		return
	var protos := sc.instantiate()
	var meshes := {}
	for n in protos.find_children("*", "MeshInstance3D", true, false):
		meshes[String(n.name)] = (n as MeshInstance3D).mesh
	proto_meshes = meshes
	# 上から見た樹冠（画質「標準」以上。近くの木は 2 枚、遠くの木は 1 枚）
	for p in info.protos:
		if quality >= 1 and String(p.lod) in ["near", "far"] and meshes.has(p.name):
			_add_crown_cards(meshes[p.name], [0.35, 0.72] if String(p.lod) == "near" else [0.5], 1 if String(p.lod) == "near" else 0)
	var bin := FileAccess.get_file_as_bytes(DIR + "instances.bin")
	var near_range: float = [700.0, 1100.0, 1500.0, 2000.0][quality]
	var tree_range: float = [2200.0, 3500.0, 5000.0, 7000.0][quality]
	var keep: float = [0.45, 0.75, 1.0, 1.0][quality]   # 軽量では木を間引く
	var tree_meshes := []
	for p in info.protos:
		if String(p.lod) in ["near", "far"] and meshes.has(p.name):
			tree_meshes.append(meshes[p.name])
	tree_material = _make_tree_material(tree_meshes)
	var off := 0
	var total := 0
	var data := {}
	for p in info.protos:
		var count := int(p.count)
		data[p.name] = [bin.slice(off, off + count * 48).to_float32_array(), bin.slice(off + count * 48, off + count * 60).to_float32_array()]
		off += count * 60
	_apply_season(data)
	for p in info.protos:
		var count := int(p.count)
		var mats: PackedFloat32Array = data[p.name][0]
		var cols: PackedFloat32Array = data[p.name][1]
		var mesh: Mesh = meshes.get(p.name)
		if mesh == null:
			continue
		var lod := String(p.lod)
		var is_tree := lod == "near" or lod == "far"
		var is_bare: bool = String(p.name) in BARE and float(tree_material.get_shader_parameter("twig_on")) > 0.5
		# 1 km 四方ごとに分ける
		var cells := {}
		for i in count:
			if is_tree and keep < 1.0 and fmod(i * 0.61803398875, 1.0) > keep:
				continue
			var x := mats[i * 12 + 9]
			var z := mats[i * 12 + 11]
			var key := Vector2i(floori(x / CELL), floori(z / CELL))
			if not cells.has(key):
				cells[key] = PackedInt32Array()
			cells[key].append(i)
		for key in cells:
			var ids: PackedInt32Array = cells[key]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.mesh = mesh
			mm.instance_count = ids.size()
			for k in ids.size():
				var i := ids[k]
				var a := i * 12
				var t := Transform3D(Basis(Vector3(mats[a], mats[a + 1], mats[a + 2]), Vector3(mats[a + 3], mats[a + 4], mats[a + 5]), Vector3(mats[a + 6], mats[a + 7], mats[a + 8])), Vector3(mats[a + 9], mats[a + 10], mats[a + 11]))
				mm.set_instance_transform(k, t)
				mm.set_instance_color(k, Color(cols[i * 3], cols[i * 3 + 1], cols[i * 3 + 2], 0.5 if is_bare else 1.0))
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			mmi.name = "%s_%d_%d" % [p.name, key.x, key.y]
			if is_tree:
				mmi.material_override = tree_material
				if lod == "near":
					mmi.visibility_range_end = near_range
					mmi.visibility_range_end_margin = 60.0
				else:
					mmi.visibility_range_begin = near_range
					mmi.visibility_range_begin_margin = 60.0
					mmi.visibility_range_end = tree_range
					mmi.visibility_range_end_margin = 300.0
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if quality > 0 and lod == "near" else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			else:
				_fix_instanced(mesh)
				mmi.visibility_range_end = [600.0, 1200.0, 1500.0, 1800.0][quality]
				# 家並みの影（画質「高」以上。夕方の長い影で町の立体感が出る）
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if quality >= 2 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mmi)
			total += ids.size()
	protos.free()
	info.instances = total


# 季節：落葉樹のうち葉を落とした木の割合を、焼いた日（bake_scenery.mjs を動かした日）ではなく今日の日付で決め直す。
# 広葉樹（葉のある形）と裸木の置き場所を 1 本ずつ入れ替える（形の高さはどちらも 1 に正規化してあり、位置・大きさはそのまま）。
# 関宿の 12 月の実写（2026-12）では土手沿いのケヤキ・ヤナギはほぼすべて葉を落としていた
const BROAD := ["proto_0", "proto_1"]   # trees.js の broad（near・far）
const BARE := ["proto_2", "proto_3"]    # trees.js の bare（near・far）

static func bare_fraction(month: int, day: int) -> float:
	var d := float(month - 1) + float(day) / 31.0   # 0 = 1 月初め
	if d < 3.0:
		return 0.85   # 1〜3 月：常緑の広葉樹（カシ・シイ）だけ葉がある
	if d < 4.0:
		return 0.85 * (4.0 - d)   # 4 月に芽吹く
	if d < 10.3:
		return 0.0
	if d < 11.5:
		return 0.85 * (d - 10.3) / 1.2   # 11 月上旬〜12 月中旬に落葉
	return 0.85


func _apply_season(data: Dictionary) -> void:
	for n in BROAD + BARE:
		if not data.has(n):
			return
	var d := Time.get_date_dict_from_system()
	var f := bare_fraction(d.month, d.day)
	if args_season >= 0.0:
		f = args_season
	# 広葉樹の色（葉が出る木に使う）：紅葉していない緑の個体から
	var greens := PackedFloat32Array()
	var bc: PackedFloat32Array = data[BROAD[0]][1]
	for i in bc.size() / 3:
		if bc[i * 3 + 1] > bc[i * 3] * 1.02:
			greens.append_array([bc[i * 3], bc[i * 3 + 1], bc[i * 3 + 2]])
	if greens.is_empty():
		greens = PackedFloat32Array([0.32, 0.42, 0.16])
	var out := {}
	for k in 2:   # 0 = near、1 = far（同じ並び）
		var all_m := PackedFloat32Array()
		var all_c := PackedFloat32Array()
		for n in [BROAD[k], BARE[k]]:
			all_m.append_array(data[n][0])
			all_c.append_array(data[n][1])
		var bm := PackedFloat32Array()
		var bcol := PackedFloat32Array()
		var nm := PackedFloat32Array()
		var ncol := PackedFloat32Array()
		var was_bare_from := (data[BROAD[k]][1] as PackedFloat32Array).size() / 3
		for i in all_m.size() / 12:
			var x := all_m[i * 12 + 9]
			var z := all_m[i * 12 + 11]
			var h := fposmod(sin(x * 12.9898 + z * 78.233) * 43758.5453, 1.0)
			var m := all_m.slice(i * 12, i * 12 + 12)
			var c := all_c.slice(i * 3, i * 3 + 3)
			if h < f:
				if i < was_bare_from:
					# 葉のあった木を裸木に：残った枯れ葉の色（trees.js の treeLook('bare')）
					var r := fposmod(h * 7.31, 1.0)
					var col := Color.from_hsv(0.07 + r * 0.04, 0.45 + r * 0.15, 0.36 + r * 0.08)
					c = PackedFloat32Array([col.r, col.g, col.b])
				nm.append_array(m)
				ncol.append_array(c)
			else:
				if i >= was_bare_from:
					var g := (i * 7919) % (greens.size() / 3)
					c = greens.slice(g * 3, g * 3 + 3)
				bm.append_array(m)
				bcol.append_array(c)
		out[BROAD[k]] = [bm, bcol]
		out[BARE[k]] = [nm, ncol]
	for p in info.protos:
		if out.has(p.name):
			data[p.name] = out[p.name]
			p.count = (out[p.name][1] as PackedFloat32Array).size() / 3


# 木以外（ヨシ・滑走路の目印など）：インスタンスの色を使い、透明部分は切り抜く
func _fix_instanced(mesh: Mesh) -> void:
	for i in mesh.get_surface_count():
		var mat := mesh.surface_get_material(i)
		if mat is BaseMaterial3D and not _fixed.has(mat):
			var bm := mat as BaseMaterial3D
			if bm.albedo_texture != null:
				# ヨシ・ススキ：葉の板と同じ切り抜き＋風揺れ（全体にインスタンスの色を掛ける）
				var sm := ShaderMaterial.new()
				sm.shader = load("res://shaders/tree.gdshader")
				# 株の絵を描き直したもの（tools/make_leaf_atlas.py：先の細い葉＋穂、枯れ草の写真のむら。根元が細い扇形で遠くで四角く見えない）
				var rt: Texture2D = load("res://data/near/reed_atlas.png") if ResourceLoader.exists("res://data/near/reed_atlas.png") else bm.albedo_texture
				sm.set_shader_parameter("atlas", rt)
				sm.set_shader_parameter("leaf_limit", 1.01)
				# ヨシは細い葉の線なので、遠くで不透明度を持ち上げすぎると株の板がそのまま四角い塊に見える
				sm.set_shader_parameter("mip_alpha", 0.12)
				_fixed[mat] = sm
				reed_materials.append(sm)
			else:
				var m := bm.duplicate() as BaseMaterial3D
				m.vertex_color_use_as_albedo = true
				m.vertex_color_is_srgb = false
				_fixed[mat] = m
		if _fixed.has(mat):
			mesh.surface_set_material(i, _fixed[mat])


# 樹木の材質：1 枚のテクスチャ（葉 3 種＋樹皮＋竹）を全種で共有。葉だけに個体ごとの色を掛け、風で少し揺らす（trees.js と同じ考え方）
func _make_tree_material(tree_meshes: Array) -> ShaderMaterial:
	var tex: Texture2D = null
	for m in tree_meshes:
		var mat := (m as Mesh).surface_get_material(0)
		if mat is BaseMaterial3D and (mat as BaseMaterial3D).albedo_texture != null:
			tex = (mat as BaseMaterial3D).albedo_texture
			break
	var sm := ShaderMaterial.new()
	sm.shader = load("res://shaders/tree.gdshader")
	# 葉を写真の葉（ambientCG LeafSet、CC0）で描き直した絵があればそれを使う（tools/make_leaf_atlas.py。UV は同じ）
	if ResourceLoader.exists("res://data/near/tree_atlas.png"):
		tex = load("res://data/near/tree_atlas.png")
	sm.set_shader_parameter("atlas", tex)
	if ResourceLoader.exists("res://data/near/twig_atlas.png"):
		sm.set_shader_parameter("twig", load("res://data/near/twig_atlas.png"))
		sm.set_shader_parameter("twig_on", 1.0)
	if ResourceLoader.exists("res://data/near/bark_albedo.jpg"):
		sm.set_shader_parameter("bark", load("res://data/near/bark_albedo.jpg"))
		sm.set_shader_parameter("bark_on", 1.0)
	return sm


func set_wind(to: float, speed: float) -> void:
	var w := Vector2(sin(to), -cos(to)) * speed
	if tree_material:
		tree_material.set_shader_parameter("wind", w)
	for m in reed_materials:
		m.set_shader_parameter("wind", w * 2.0)


# 木の形は縦の板を交差させたもので、真上から見ると板が細い線になって樹冠が消え、幹だけの「棒」に見える。
# 葉の板と同じ絵を水平な板にして樹冠の高さに 3 枚足す（横から見ると線になるので見た目は変わらない）。
# 大きさは各高さでの葉の広がりから決める（杉は上ほど小さく、広葉樹は丸く）
# keep_lods：取り込み時の自動 LOD のうち残す段数。粗い段は細い葉の板から先に間引くので、100〜200 m 先の木が幹だけの「棒」になる
# （近く用は 1 段目だけ残し、遠く用はもともと 30〜100 三角形なので LOD を使わない）
func _add_crown_cards(mesh: Mesh, levels: Array, keep_lods := 99) -> void:
	if not (mesh is ArrayMesh) or mesh.get_surface_count() != 1 or mesh.has_meta("crown"):
		return
	mesh.set_meta("crown", true)
	var arr := mesh.surface_get_arrays(0)
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
	if uv.size() != v.size():
		return
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	var idx_n := idx.size()
	# 葉の板の絵の範囲：葉の三角形（3 頂点とも u < 0.75）の UV の外接矩形
	var rect := Rect2()
	var tri := idx.size() / 3 if idx.size() > 0 else v.size() / 3
	for t in tri:
		var i0 := idx[t * 3] if idx.size() > 0 else t * 3
		var i1 := idx[t * 3 + 1] if idx.size() > 0 else t * 3 + 1
		var i2 := idx[t * 3 + 2] if idx.size() > 0 else t * 3 + 2
		if uv[i0].x < 0.75 and uv[i1].x < 0.75 and uv[i2].x < 0.75:
			rect = Rect2(uv[i0], Vector2.ZERO).expand(uv[i1]).expand(uv[i2])
			if rect.size.x > 0.01 and rect.size.y > 0.01:
				break
	if rect.size.x <= 0.01:
		return
	var y0 := 1e9
	var y1 := -1e9
	for i in v.size():
		if uv[i].x < 0.75:
			y0 = minf(y0, v[i].y)
			y1 = maxf(y1, v[i].y)
	if y1 - y0 < 0.05:
		return
	var nv := v.size()
	var add_v := PackedVector3Array()
	var add_uv := PackedVector2Array()
	var add_i := PackedInt32Array()
	for k in levels.size():
		var y: float = y0 + (y1 - y0) * levels[k]
		var band := (y1 - y0) * 0.2
		var r := 0.0
		for i in v.size():
			if uv[i].x < 0.75 and absf(v[i].y - y) < band:
				r = maxf(r, Vector2(v[i].x, v[i].z).length())
		if r < 0.02:
			continue
		r *= 0.9
		var ang := k * 0.65
		var ax := Vector3(cos(ang), 0, sin(ang)) * r
		var az := Vector3(-sin(ang), 0, cos(ang)) * r
		var base := nv + add_v.size()
		add_v.append_array([Vector3(0, y, 0) - ax - az, Vector3(0, y, 0) + ax - az, Vector3(0, y, 0) + ax + az, Vector3(0, y, 0) - ax + az])
		add_uv.append_array([rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)])
		add_i.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
	if add_v.is_empty():
		return
	if idx.size() == 0:
		for i in nv:
			idx.append(i)
	var n := add_v.size()
	arr[Mesh.ARRAY_VERTEX] = v + add_v
	arr[Mesh.ARRAY_TEX_UV] = uv + add_uv
	arr[Mesh.ARRAY_INDEX] = idx + add_i
	if arr[Mesh.ARRAY_NORMAL] != null:
		var nn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		for i in n:
			nn.append(Vector3.UP)
		arr[Mesh.ARRAY_NORMAL] = nn
	if arr[Mesh.ARRAY_TANGENT] != null:
		var tg: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT]
		for i in n:
			tg.append_array([1.0, 0.0, 0.0, 1.0])
		arr[Mesh.ARRAY_TANGENT] = tg
	if arr[Mesh.ARRAY_COLOR] != null:
		var cc: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		for i in n:
			cc.append(Color.WHITE)
		arr[Mesh.ARRAY_COLOR] = cc
	# UV2.x = 1 が樹冠の水平な板（tree.gdshader が低い角度から見たときに消す。横から見ると棚のような線になるので）
	var u2: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV2] if arr[Mesh.ARRAY_TEX_UV2] != null else PackedVector2Array()
	if u2.size() != nv:
		u2.resize(nv)
		u2.fill(Vector2.ZERO)
	for i in n:
		u2.append(Vector2(1.0, 0.0))
	arr[Mesh.ARRAY_TEX_UV2] = u2
	# 取り込み時に作られた LOD（遠くほど三角形を減らした索引）も引き継ぎ、樹冠の板を足す。
	# 引き継がないと遠くの木もすべて最も細かい形で描かれ、描画が倍以上重くなる
	var sd := RenderingServer.mesh_get_surface(mesh.get_rid(), 0)
	var wide16: bool = (sd.get("index_data", PackedByteArray()) as PackedByteArray).size() == idx_n * 2
	var lods := {}
	var all_lods: Array = sd.get("lods", [])
	for l in all_lods.slice(0, keep_lods):
		var bytes: PackedByteArray = l.index_data
		var ints := PackedInt32Array()
		if wide16:
			ints.resize(bytes.size() / 2)
			for i in ints.size():
				ints[i] = bytes.decode_u16(i * 2)
		else:
			ints = bytes.to_int32_array()
		ints.append_array(add_i)
		lods[float(l.edge_length)] = ints
	var mat := mesh.surface_get_material(0)
	(mesh as ArrayMesh).clear_surfaces()
	(mesh as ArrayMesh).add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], lods)
	mesh.surface_set_material(0, mat)
