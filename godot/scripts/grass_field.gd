# 地面の近くの草の葉：カメラのまわり（画質で 20〜45 m）にだけ、立体の草の株を 8 m 四方のタイルごとに置く。
# 株の置き場所と高さ（地形）は CPU で一度だけ計算し、草地かどうか・色・遠くで縮める処理は GPU（shaders/grass.gdshader）。
# 写真だけの地面は低空・着陸の直前に「緑の絵」に見えるので、そこに本物の高さのある草を足す。軽量では使わない。
class_name GrassField
extends Node3D

const TILE := 8.0
const BLADES := 10           # 1 株の葉の数
const MAX_AGL := 70.0        # これより高いと作らない（上からは見えない）
const NEAR_FULL := 10.0      # これより近いタイルは株を間引かない [m]

var terrain: Terrain
var material: ShaderMaterial
var mesh: ArrayMesh
var radius := 0.0
var density := 0.0            # 株 / m²
var tiles := {}               # Vector2i → MultiMeshInstance3D
var pool: Array[MultiMeshInstance3D] = []


func setup(t: Terrain) -> void:
	terrain = t
	mesh = _clump_mesh()
	material = ShaderMaterial.new()
	material.shader = load("res://shaders/grass.gdshader")
	var near := "res://data/near/"
	if ResourceLoader.exists(near + "grass_albedo.jpg"):
		material.set_shader_parameter("grass_tex", load(near + "grass_albedo.jpg"))
	if ResourceLoader.exists(near + "dry_albedo.jpg"):
		material.set_shader_parameter("dry_tex", load(near + "dry_albedo.jpg"))
	mesh.surface_set_material(0, material)
	# 写真と素材マスクは地面の材質と同じもの
	if terrain.materials.size() >= 2:
		var md := terrain.materials[0]
		var mw := terrain.materials[1]
		material.set_shader_parameter("photo_d", md.get_shader_parameter("photo"))
		material.set_shader_parameter("photo_w", mw.get_shader_parameter("photo"))
		material.set_shader_parameter("photo_lo", md.get_shader_parameter("photo_lo"))
		material.set_shader_parameter("photo_hi", md.get_shader_parameter("photo_hi"))
		material.set_shader_parameter("rect_d", Vector4(terrain.dxmin, terrain.dzmin, 1.0 / terrain.dwidth, 1.0 / terrain.ddepth))
		material.set_shader_parameter("rect_w", Vector4(terrain.wxmin, terrain.wzmin, 1.0 / terrain.wsize, 1.0 / terrain.wsize))
		var mk = md.get_shader_parameter("pbr_mask")
		if mk:
			material.set_shader_parameter("mask", mk)
			material.set_shader_parameter("mask_rect", md.get_shader_parameter("pbr_mask_rect"))
			material.set_shader_parameter("mask_on", 1.0)
	if ResourceLoader.exists("res://data/scenery/water_mask.png"):
		material.set_shader_parameter("water", load("res://data/scenery/water_mask.png"))
		material.set_shader_parameter("water_on", 1.0)


# 画質：0＝なし、1＝半径 28 m、2＝45 m、3＝60 m（遠いタイルほど株を間引き、そのぶん葉を太くする）
func set_quality(q: int) -> void:
	var r: float = [0.0, 28.0, 45.0, 60.0][clampi(q, 0, 3)]
	var d: float = [0.0, 9.0, 14.0, 18.0][clampi(q, 0, 3)]
	if r == radius and d == density:
		return
	radius = r
	density = d
	material.set_shader_parameter("radius", radius)
	for k in tiles.keys():
		_release(k)


func sync_params(ground: ShaderMaterial, wind: Vector2) -> void:
	material.set_shader_parameter("photo_grade", ground.get_shader_parameter("photo_grade"))
	material.set_shader_parameter("wind", wind)
	if ground.get_shader_parameter("cloud_shadow_on"):
		material.set_shader_parameter("cloud_shadow", ground.get_shader_parameter("cloud_shadow"))
		material.set_shader_parameter("cloud_rect", ground.get_shader_parameter("cloud_rect"))
		material.set_shader_parameter("cloud_shadow_on", ground.get_shader_parameter("cloud_shadow_on"))


# 毎フレーム：カメラのまわりのタイルを用意し、離れたタイルを片付ける（1 フレームに作るのは数枚まで）
func update(cam: Vector3, budget := 3) -> void:
	if radius <= 0.0:
		return
	var agl := cam.y - terrain.height(cam.x, cam.z)
	if agl > MAX_AGL:
		if tiles.size() > 0:
			for k in tiles.keys():
				_release(k)
		return
	var reach := radius + TILE
	var c := Vector2i(floori(cam.x / TILE), floori(cam.z / TILE))
	var n := ceili(reach / TILE)
	# 片付け
	for k in tiles.keys():
		var kk: Vector2i = k
		if _tile_dist(kk, cam) > reach + TILE:
			_release(kk)
	# 遠いタイルほど株を間引く（並びは乱数なので、先頭から使えば一様に減る）
	for k in tiles:
		var mi: MultiMeshInstance3D = tiles[k]
		var dd := maxf(_tile_dist(k, cam), 1.0)
		mi.multimesh.visible_instance_count = int(mi.multimesh.instance_count * clampf(pow(NEAR_FULL / dd, 1.6), 0.12, 1.0))
	# 近い順に作る
	var want: Array = []
	for j in range(-n, n + 1):
		for i in range(-n, n + 1):
			var k := Vector2i(c.x + i, c.y + j)
			if tiles.has(k):
				continue
			var dd := _tile_dist(k, cam)
			if dd <= reach:
				want.append([dd, k])
	want.sort_custom(func(a, b): return a[0] < b[0])
	for w in want.slice(0, budget):
		_make(w[1])


func _tile_dist(k: Vector2i, cam: Vector3) -> float:
	var cx := clampf(cam.x, k.x * TILE, (k.x + 1) * TILE)
	var cz := clampf(cam.z, k.y * TILE, (k.y + 1) * TILE)
	return Vector2(cam.x - cx, cam.z - cz).length()


func _release(k: Vector2i) -> void:
	var mi: MultiMeshInstance3D = tiles[k]
	tiles.erase(k)
	mi.visible = false
	pool.append(mi)


func _make(k: Vector2i) -> void:
	var mi: MultiMeshInstance3D
	if pool.size() > 0:
		mi = pool.pop_back()
	else:
		mi = MultiMeshInstance3D.new()
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.multimesh = MultiMesh.new()
		mi.multimesh.transform_format = MultiMesh.TRANSFORM_3D
		add_child(mi)
	var count := int(TILE * TILE * density)
	var mm := mi.multimesh
	mm.instance_count = 0
	mm.mesh = mesh
	mm.instance_count = count
	var x0 := k.x * TILE
	var z0 := k.y * TILE
	mi.position = Vector3(x0, 0.0, z0)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(k)
	var ymin := INF
	var ymax := -INF
	for i in count:
		var x := rng.randf() * TILE
		var z := rng.randf() * TILE
		var y := terrain.height(x0 + x, z0 + z) - 0.02
		ymin = minf(ymin, y)
		ymax = maxf(ymax, y)
		# 高さ 6〜14 cm（刈った芝）。ところどころ刈り残しの伸びた株（〜35 cm）
		var h := lerpf(0.06, 0.14, rng.randf()) * (2.0 if rng.randf() < 0.05 else 1.0)
		var wdt := lerpf(0.7, 1.3, rng.randf())
		var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(wdt, h, wdt))
		mm.set_instance_transform(i, Transform3D(b, Vector3(x, y, z)))
	mi.custom_aabb = AABB(Vector3(-0.3, ymin - 0.1, -0.3), Vector3(TILE + 0.6, ymax - ymin + 0.8, TILE + 0.6))
	mi.visible = true
	tiles[k] = mi
	var dd := maxf(_tile_dist(k, terrain.get_viewport().get_camera_3d().global_position), 1.0) if terrain.get_viewport() and terrain.get_viewport().get_camera_3d() else 1.0
	mm.visible_instance_count = int(count * clampf(pow(NEAR_FULL / dd, 1.6), 0.12, 1.0))


# 1 株：根元から放射状に伸びて先が細くなる葉（高さ 1 に正規化。インスタンスの縦の倍率が実際の高さ）
func _clump_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for b in BLADES:
		var ang := TAU * (b + rng.randf() * 0.6) / BLADES
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-dir.z, 0.0, dir.x)
		var r0 := rng.randf_range(0.0, 0.09)
		var lean := rng.randf_range(0.02, 0.07)     # 先の倒れ [m]（横方向は株の高さで伸ばさない）
		var hh := rng.randf_range(0.6, 1.0)
		var w0 := rng.randf_range(0.012, 0.02)
		var pts := []
		for s in 3:
			var t := s / 2.0
			var c := dir * (r0 + lean * hh * t * t) + Vector3(0.0, hh * t, 0.0)
			pts.append([c, w0 * (1.0 - t * 0.85), t])
		var n := (dir * -1.0 + Vector3.UP * 0.6).normalized()
		for s in 2:
			var a: Vector3 = pts[s][0]
			var c2: Vector3 = pts[s + 1][0]
			var wa: float = pts[s][1]
			var wc: float = pts[s + 1][1]
			var ta: float = pts[s][2]
			var tc: float = pts[s + 1][2]
			var v := [a - side * wa, a + side * wa, c2 + side * wc, c2 - side * wc]
			var uv := [Vector2(0, ta), Vector2(1, ta), Vector2(1, tc), Vector2(0, tc)]
			for idx in [0, 1, 2, 0, 2, 3]:
				st.set_normal(n)
				st.set_uv(uv[idx])
				st.add_vertex(v[idx])
	return st.commit()
