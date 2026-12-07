# 積雲：上昇気流の上（雲底）にでき、気流の寿命に合わせて育って消える。遠くには景観用の雲。
# 配置の考え方は src/world/clouds.js と同じ（綿のかたまり＝ビルボードの板を重ねる）。
# 雲の影は、雲の位置を太陽の向きへ地面に投影した影マップを作り、地面のシェーダーで日なたを暗くする。
class_name Clouds
extends Node3D

const SHADOW_HALF := 30000.0   # 影マップの範囲（原点から ±30 km）
const SHADOW_N := 256

var atmo: Atmo
var height: Callable
var centers := []
var puffs := []
var mm: MultiMesh
var material: ShaderMaterial
var shadow_tex: ImageTexture
var sun_dir := Vector3.UP
var _timer := 0.0
var billboards: MultiMeshInstance3D
var show_billboards := true   # 立体雲（volume_clouds.gd）を使う間は板の雲を隠す
var _seed := 5


func _rnd() -> float:
	_seed = (_seed * 16807) % 2147483647
	return float(_seed) / 2147483647.0


func build(a: Atmo, h: Callable, quality: int, sun: Vector3) -> void:
	atmo = a
	height = h
	sun_dir = sun.normalized()
	for c in get_children():
		c.queue_free()
	centers.clear()
	puffs.clear()
	var base := atmo.cloud_base
	for t in atmo.thermals:
		var c2 := atmo.thermal_center(t, base)
		centers.append({"x": c2.x, "z": c2.y, "size": t.r * 1.6 + 150.0, "tall": 250.0 + t.w * 120.0, "t": t, "grow": 1.0})
	var extra: int = [8, 25, 45, 70][quality]
	for i in extra:
		var ang := _rnd() * TAU
		var d := 5000.0 + _rnd() * 45000.0
		centers.append({"x": cos(ang) * d, "z": sin(ang) * d, "size": 400.0 + _rnd() * 900.0, "tall": 200.0 + _rnd() * 600.0, "t": null, "grow": 1.0})
	var per: int = [16, 30, 40, 54][quality]
	for c in centers:
		var g0: float = height.call(c.x, c.z) + base
		# 積雲らしい形：底は雲底の高さで平ら（シェーダーで切る）、上はドーム状（中心ほど高く盛り上がる）。
		# 綿のかたまりは小さめ・多めにして、玉が積み重なったように見えないようにする
		var R: float = c.size * 0.55
		for i in per:
			var ang := _rnd() * TAU
			var rn := sqrt(_rnd())
			var r: float = rn * R
			var dome := sqrt(maxf(0.0, 1.0 - rn * rn * 0.9))
			var hr: float = pow(_rnd(), 1.25) * dome
			var s: float = c.size * (0.44 + _rnd() * 0.2) * (1.0 - 0.3 * hr)
			puffs.append({"c": c, "dx": cos(ang) * r, "dz": sin(ang) * r, "y": g0 + hr * c.tall + s * 0.22, "s": s, "hr": hr, "rot": _rnd() * TAU, "b": g0})
	mm = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.use_colors = true   # 色の欄に「雲全体の中心までのずれと半径」を入れて、雲全体を 1 つの塊として陰を付ける
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	mm.mesh = quad
	mm.instance_count = puffs.size()
	material = ShaderMaterial.new()
	material.shader = load("res://shaders/cloud.gdshader")
	material.set_shader_parameter("puff", _puff_texture())
	# 雲は露出の絞り（main.gd）を打ち消して白さを保つ。Compatibility はグローが無く灰色っぽいのでさらに明るく
	var fp := RenderingServer.get_current_rendering_method() == "forward_plus"
	material.set_shader_parameter("bright", 0.95 / 0.88 if fp else 1.05 / 0.8 * 0.85)
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = material
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.custom_aabb = AABB(Vector3(-60000, -1000, -60000), Vector3(120000, 8000, 120000))
	mmi.visible = show_billboards
	billboards = mmi
	add_child(mmi)
	shadow_tex = ImageTexture.create_from_image(Image.create(SHADOW_N, SHADOW_N, false, Image.FORMAT_L8))
	set_sun(sun)
	update(0.0, 999.0)


func set_sun(sun: Vector3) -> void:
	sun_dir = sun.normalized()
	if material:
		material.set_shader_parameter("sun_dir", sun_dir)


# time：飛行の経過時間（上昇気流の寿命）、dt：前回からの実時間
func update(time: float, dt: float) -> void:
	_timer += dt
	if _timer < 0.5 or mm == null:
		return
	_timer = 0.0
	var ph := Atmo.Phase.new()
	for c in centers:
		if c.t != null:
			atmo.phase(c.t, time, ph)
			# 若い気流（泡がまだ雲底に届いていない）と止まった気流には雲がない。届くと育ち、弱まると消える
			var reached := clampf(ph.top / maxf(1.0, atmo.cloud_base) * 1.2 - 0.2, 0.0, 1.0) if ph.top != INF else 1.0
			c.grow = clampf(ph.env * 1.3, 0.0, 1.0) * reached
			c.ox = ph.ox
			c.oz = ph.oz
	# 半透明の板は奥から順に描かないと、奥の暗い板が手前の明るい板の上に灰色のまだらを作るので、カメラから遠い順に並べ直す
	var cam := get_viewport().get_camera_3d()
	var eye := cam.global_position if cam else Vector3.ZERO
	var order := range(puffs.size())
	var dist := PackedFloat32Array()
	dist.resize(puffs.size())
	for i in puffs.size():
		var p: Dictionary = puffs[i]
		var c: Dictionary = p.c
		var sp := 0.35 + 0.65 * float(c.grow)
		dist[i] = Vector2(c.x + c.get("ox", 0.0) + p.dx * sp - eye.x, c.z + c.get("oz", 0.0) + p.dz * sp - eye.z).length_squared() + (p.y - eye.y) * (p.y - eye.y)
	order.sort_custom(func(a, b): return dist[a] > dist[b])
	for k in puffs.size():
		var i: int = order[k]
		var p: Dictionary = puffs[i]
		var c: Dictionary = p.c
		var g: float = c.grow
		# 育ち始めの雲は小さくまとまった塊（かたまりの間隔も一緒に縮める。大きさだけ縮めると綿が点々に散って見える）
		var spread := 0.35 + 0.65 * g
		var x: float = c.x + c.get("ox", 0.0) + p.dx * spread
		var z: float = c.z + c.get("oz", 0.0) + p.dz * spread
		var s: float = p.s * (0.45 + 0.55 * g) if g > 0.02 else 0.0
		mm.set_instance_transform(k, Transform3D(Basis.IDENTITY, Vector3(x, p.y - (1.0 - g) * 80.0 * p.hr, z)))
		mm.set_instance_custom_data(k, Color(s, s * 0.8, p.rot, p.hr))
		# 色の欄：雲底の中心（板の中心からのずれ）と雲全体の半径。シェーダーで陰の向きと平らな雲底に使う
		var cr: float = maxf(c.size * 0.6, c.tall * 0.7) * (0.45 + 0.55 * g)
		mm.set_instance_color(k, Color(c.x + c.get("ox", 0.0) - x, float(p.b) - (p.y - (1.0 - g) * 80.0 * p.hr), c.z + c.get("oz", 0.0) - z, cr))
	_update_shadow()


# 雲の影マップ：雲のかたまりを太陽の向きへ地面に投影した円（縁はぼかす）
func _update_shadow() -> void:
	var img := Image.create(SHADOW_N, SHADOW_N, false, Image.FORMAT_L8)
	var px := 2.0 * SHADOW_HALF / SHADOW_N
	var k := atmo.cloud_base / maxf(0.15, sun_dir.y)
	var off := Vector2(-sun_dir.x, -sun_dir.z) * k
	for c in centers:
		var g: float = c.grow
		if g <= 0.05:
			continue
		var cx: float = c.x + c.get("ox", 0.0) + off.x
		var cz: float = c.z + c.get("oz", 0.0) + off.y
		var r: float = c.size * 0.5 * (0.4 + 0.6 * g)
		var i0 := int((cx - r * 1.3 + SHADOW_HALF) / px)
		var i1 := int((cx + r * 1.3 + SHADOW_HALF) / px)
		var j0 := int((cz - r * 1.3 + SHADOW_HALF) / px)
		var j1 := int((cz + r * 1.3 + SHADOW_HALF) / px)
		for j in range(maxi(j0, 0), mini(j1 + 1, SHADOW_N)):
			for i in range(maxi(i0, 0), mini(i1 + 1, SHADOW_N)):
				var wx := -SHADOW_HALF + (i + 0.5) * px
				var wz := -SHADOW_HALF + (j + 0.5) * px
				var d := Vector2(wx - cx, wz - cz).length() / r
				var v := (1.0 - smoothstep(0.6, 1.25, d)) * minf(1.0, g * 1.2)
				if v > 0.0:
					img.set_pixel(i, j, Color(maxf(img.get_pixel(i, j).r, v), 0, 0))
	shadow_tex.update(img)


func shadow_params() -> Vector3:
	return Vector3(-SHADOW_HALF, -SHADOW_HALF, 1.0 / (2.0 * SHADOW_HALF))


# 綿のかたまり 1 枚：R＝細かな濃淡、A＝不透明度（中心ほど濃く、縁はノイズで崩す）
func _puff_texture() -> ImageTexture:
	var S := 128
	var nz := FastNoiseLite.new()
	nz.seed = 17
	nz.frequency = 0.035
	nz.fractal_octaves = 4
	var img := Image.create(S, S, true, Image.FORMAT_RGBA8)
	for y in S:
		for x in S:
			var nx := (x + 0.5) / S * 2.0 - 1.0
			var ny := (y + 0.5) / S * 2.0 - 1.0
			var r := sqrt(nx * nx + ny * ny)
			var n := nz.get_noise_2d(x, y) * 0.5 + 0.5
			var radial := maxf(0.0, 1.0 - r * (0.95 + (0.5 - n) * 0.35))
			var rim := smoothstep(0.0, 0.2, 1.0 - r)
			var alpha := pow(minf(1.0, radial * 1.7), 1.35) * rim
			img.set_pixel(x, y, Color(n, radial, 0.0, alpha))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)
