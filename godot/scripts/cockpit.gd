# コックピット（室内ビュー）。内装の形は Blender 製の glTF（data/models/cockpit_<機体>.glb、blender/cockpit/*.py）を読み、
# その中の目印のノードに、計器の文字盤・立体の針・デジタル画面・コンパスカードを付けて動かす。
#   inst_<種類>_<呼び径mm>       丸型計器（asi・alt・vario・rpm・map・oilt・cht・fuel・slip）
#   scr_<種類>_<幅mm>x<高さmm>   デジタル画面（lxvario・flarm・radio・xpdr・engine）
#   stick / stick_2・pedal_L/R(_2)・brake_lever・trim_lever・throttle・prop_lever・choke・compass_card
#   grip_R（右手）・shoulder_R（右肩）
# 文字盤は起動時に 1 回描いてミップマップ付きの画像にし、針は毎フレーム回す。画面は 0.1 秒ごとに描き直す。
class_name Cockpit
extends Node3D

# 内装の描画の層（main.gd の操縦席専用の太陽だけが照らす。近くだけの細かい影を付ける）
const LAYER := 2
const MODELS := {"glider": "duo_discus_t", "dimona": "super_dimona", "extra": "extra_330", "shinden": "shinden", "hondajet": "hondajet"}
const YAW_STRING := {"glider": Vector3(0, 0.63, -2.98), "dimona": Vector3(-0.3, 0.86, -1.42), "extra": Vector3(0, 0.50, -0.98),
	"shinden": Vector3(0, 0.75, -1.55), "hondajet": Vector3(0, 0.80, -3.6)}
# 表示する回転数への換算（飛行コアの rpm は 1800〜5500 の共通の目盛り）：Extra はプロペラ 2700 rpm、震電はハ43 の 2900 rpm、
# ホンダジェットはファン回転数 N1 [%]
const RPM_SCALE := {"extra": 2700.0 / 5500.0, "shinden": 2900.0 / 5500.0, "hondajet": 100.0 / 5500.0}
const BIG_SCREENS := ["pfd", "pfd2", "mfd"]   # 大きな画面は 1 mm あたりの画素を減らしてテクスチャに収める
# 室内ビューで隠す外形 glb の部品（この内装に同じものがあるもの）
const HIDE := {"glider": ["interior_shell", "pilot_1_seat", "pilot_1_seatback"], "dimona": ["interior_shell", "pilot_1_seat", "pilot_1_seatback", "pilot_2_seat", "pilot_2_seatback"], "extra": ["interior_shell", "pilot_1_seat", "pilot_1_seatback"],
	"shinden": ["interior_shell", "pilot_1_seat", "pilot_1_seatback"],
	"hondajet": ["interior_shell", "pilot_1_seat", "pilot_1_seatback", "pilot_2_seat", "pilot_2_seatback"]}
const PX_PER_MM := 4.0
const FACE_SCALE := 0.9          # 呼び径に対する文字盤の直径

var type := "glider"
var eye := Vector3.ZERO
var nodes := {}                  # 名前 → Node3D（glb の中）
var sticks: Array[Node3D] = []
var pedals_l: Array[Node3D] = []
var pedals_r: Array[Node3D] = []
var hand: MeshInstance3D
var arm: MeshInstance3D
var yaw: Node3D
var dials := []                  # {kind, needles: [Node3D], value: float, extra}
var compass_card: Node3D
var faces_vp: SubViewport
var faces_mats: Array[StandardMaterial3D] = []
var screens_vp: SubViewport
var screens: CockpitScreens
var _timer := 0.0
var _prev_heading := 0.0
var _turn := 0.0
var _oil := 15.0
var _cht := 15.0
var _compass_swing := 0.0
var _compass_v := 0.0
var _smooth := {}


static func create(visual: AircraftVisual, kind: String) -> Cockpit:
	var c := Cockpit.new()
	c.name = "Cockpit"
	c.type = kind
	c.eye = visual.eye
	c.visible = false
	visual.add_child(c)
	c._build(visual)
	c._set_layer(c)
	return c


# 外形（胴体・キャノピー枠・主翼など）の影を内装に落とす：外形と同じ形の「影だけ」の複製を第 2 層に置く。
# 外形そのものは本物の太陽（第 1 層）で照らすので、第 2 層に入れると二重に照らされてしまうため複製にする。
# 透明なキャノピーのガラスは影を落とさない（半透明の材質は影の地図に入らない）
func _shadow_proxies(n: Node, visual: AircraftVisual) -> void:
	if n == visual.self_pilot or n in visual.hide_in_cockpit or n is Cockpit:
		return
	if n is MeshInstance3D and not String(n.name).begins_with("prop_disc"):
		var mi := n as MeshInstance3D
		var px := MeshInstance3D.new()
		px.name = "cockpit_shadow"
		px.mesh = mi.mesh
		if not mi.skeleton.is_empty():
			px.skeleton = NodePath("../" + str(mi.skeleton))   # 骨（主翼のしなり）は親から見た道のりなので 1 段上から
		px.skin = mi.skin
		px.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		px.layers = LAYER
		mi.add_child(px)
		_proxy_children(mi, visual)
		return
	for c in n.get_children():
		_shadow_proxies(c, visual)


func _proxy_children(mi: Node, visual: AircraftVisual) -> void:
	for c in mi.get_children():
		if c.name != "cockpit_shadow":
			_shadow_proxies(c, visual)


# ---------------- 内装の素材感 ----------------
# Blender の内装は単色の材質（ck_<名前>）なので、Godot 側で表面の細かな凹凸・つやのムラ・色のムラを足す。
# 模様は機体の座標に貼る三方向投影（UV 不要）。布は織り目、ゲルコートは柚子肌、起毛のグレアシールドはベルベットの縁の光。
# 画面確認用 --noskin で従来の単色。
static var _tex := {}

static func _noise_tex(key: String, size: int, freq: float, octaves: int, normal: bool, strength := 4.0) -> Texture2D:
	if _tex.has(key):
		return _tex[key]
	var fn := FastNoiseLite.new()
	fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fn.fractal_octaves = octaves
	fn.frequency = freq
	fn.seed = key.hash() & 0xffff
	var t := NoiseTexture2D.new()
	t.width = size
	t.height = size
	t.seamless = true
	t.noise = fn
	t.as_normal_map = normal
	t.bump_strength = strength
	t.generate_mipmaps = true
	_tex[key] = t
	return t


# 織り目（平織り）の法線：縦糸と横糸が交互に浮き沈みする高さを描いて法線にする
static func _weave_tex() -> Texture2D:
	if _tex.has("weave"):
		return _tex["weave"]
	var n := 128
	var img := Image.create(n, n, false, Image.FORMAT_RF)
	var cells := 16.0
	for y in n:
		for x in n:
			var u := float(x) / n * cells
			var v := float(y) / n * cells
			var cu := int(floor(u))
			var cv := int(floor(v))
			var fu := u - cu
			var fv := v - cv
			# 糸の断面は丸い。どちらの糸が上かは市松模様
			var warp := sin(PI * fu)
			var weft := sin(PI * fv)
			var over := (cu + cv) % 2 == 0
			var h := (warp * 0.7 + 0.3 * sin(PI * fv)) if over else (weft * 0.7 + 0.3 * sin(PI * fu))
			img.set_pixel(x, y, Color(h, 0, 0))
	img.convert(Image.FORMAT_RGBA8)
	img.bump_map_to_normal_map(6.0)
	img.generate_mipmaps()
	var t := ImageTexture.create_from_image(img)
	_tex["weave"] = t
	return t


# 名前ごとの作り：[法線の模様, 1 m あたりの繰り返し, 凹凸の強さ, 粗さ, クリアコート, 縁の光（布の起毛）, 色ムラ]
const SKIN := {
	"gel": ["peel", 18.0, 0.18, 0.28, 0.7, 0.0, 0.06],
	"shell": ["peel", 14.0, 0.25, 0.55, 0.25, 0.0, 0.18],
	"floor": ["scuff", 9.0, 0.35, 0.8, 0.0, 0.0, 0.25],
	"frame": ["powder", 150.0, 0.12, 0.55, 0.0, 0.0, 0.08],
	"panel": ["powder", 150.0, 0.12, 0.65, 0.0, 0.0, 0.08],
	"console": ["powder", 150.0, 0.12, 0.6, 0.0, 0.0, 0.1],
	"bezel": ["powder", 90.0, 0.2, 0.45, 0.0, 0.0, 0.0],
	"black": ["powder", 90.0, 0.2, 0.5, 0.0, 0.0, 0.05],
	"hood": ["flock", 160.0, 0.45, 1.0, 0.0, 0.45, 0.12],
	"seat": ["weave", 70.0, 0.55, 0.95, 0.0, 0.5, 0.15],
	"strap": ["weave", 220.0, 0.6, 0.85, 0.0, 0.4, 0.1],
	"suit": ["weave", 140.0, 0.45, 0.9, 0.0, 0.5, 0.15],
	"grip": ["flock", 220.0, 0.35, 0.65, 0.0, 0.0, 0.05],
	"rubber": ["flock", 220.0, 0.35, 0.85, 0.0, 0.0, 0.05],
	"shoe": ["scuff", 40.0, 0.3, 0.7, 0.0, 0.0, 0.15],
}


func _skin(root: Node) -> void:
	if root is MeshInstance3D:
		var mi := root as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i) as StandardMaterial3D
			if m == null or not m.resource_name.begins_with("ck_"):
				continue
			var key := m.resource_name.substr(3)
			if not SKIN.has(key):
				continue
			if not _tex.has("mat_" + type + key):
				_tex["mat_" + type + key] = _skinned(m, SKIN[key])
			mi.set_surface_override_material(i, _tex["mat_" + type + key])
	for c in root.get_children():
		_skin(c)


static func _skinned(src: StandardMaterial3D, spec: Array) -> StandardMaterial3D:
	var m := src.duplicate() as StandardMaterial3D
	var kind: String = spec[0]
	var nt: Texture2D
	match kind:
		"weave":
			nt = _weave_tex()
		"peel":
			nt = _noise_tex("peel", 256, 0.06, 2, true, 3.0)
		"scuff":
			nt = _noise_tex("scuff", 256, 0.02, 4, true, 6.0)
		"powder":
			nt = _noise_tex("powder", 256, 0.2, 2, true, 4.0)
		_:
			nt = _noise_tex("flock", 256, 0.35, 2, true, 6.0)
	m.normal_enabled = true
	m.normal_texture = nt
	m.normal_scale = spec[2]
	m.uv1_triplanar = true
	m.uv1_triplanar_sharpness = 4.0
	m.uv1_scale = Vector3.ONE * float(spec[1])
	m.roughness = spec[3]
	# つやのムラ（手の脂・拭き跡・すれ）：大きめの斑で粗さを上下させる
	m.roughness_texture = _variation_tex(0.35)
	m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	if spec[4] > 0.0:
		m.clearcoat_enabled = true
		m.clearcoat = spec[4]
		m.clearcoat_roughness = 0.12
	if spec[5] > 0.0:
		# 布・起毛：かすめて見る縁が白っぽく光る（ベルベットの光沢）
		m.rim_enabled = true
		m.rim = spec[5]
		m.rim_tint = 0.6
	if spec[6] > 0.0:
		# 色のムラ（日焼け・汚れ・色あせ）：細かい凹凸とは別の大きな斑を掛ける
		m.detail_enabled = true
		m.detail_mask = null
		m.detail_blend_mode = BaseMaterial3D.BLEND_MODE_MUL
		m.detail_albedo = _variation_tex(float(spec[6]))
		m.detail_uv_layer = BaseMaterial3D.DETAIL_UV_1
	return m


# ムラ：1〜(1−amount) の斑（掛け算で使う。色ムラ＝汚れ・色あせ、粗さのムラ＝手の脂・拭き跡）
static func _variation_tex(amount: float) -> Texture2D:
	var key := "var%.2f" % amount
	if _tex.has(key):
		return _tex[key]
	var n := 256
	var fn := FastNoiseLite.new()
	fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fn.fractal_octaves = 4
	fn.frequency = 0.01
	fn.seed = 77
	var img := Image.create(n, n, true, Image.FORMAT_RGB8)
	for y in n:
		for x in n:
			# 繰り返しの継ぎ目が出ないように 4 隅を混ぜる
			var fx := float(x) / n
			var fy := float(y) / n
			var v := fn.get_noise_2d(x, y) * (1.0 - fx) * (1.0 - fy) + fn.get_noise_2d(x - n, y) * fx * (1.0 - fy) \
				+ fn.get_noise_2d(x, y - n) * (1.0 - fx) * fy + fn.get_noise_2d(x - n, y - n) * fx * fy
			var g := clampf(1.0 - amount * (0.5 + 0.9 * v), 0.0, 1.0)
			img.set_pixel(x, y, Color(g, g, g))
	img.generate_mipmaps()
	var t := ImageTexture.create_from_image(img)
	_tex[key] = t
	return t


func _set_layer(n: Node) -> void:
	if n is VisualInstance3D:
		(n as VisualInstance3D).layers = LAYER
	for ch in n.get_children():
		_set_layer(ch)


func _mat(col: Color, rough := 0.6, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	return m


func _add(mesh: Mesh, m: Material, pos: Vector3, parent: Node3D = self) -> MeshInstance3D:
	var o := MeshInstance3D.new()
	o.mesh = mesh
	o.material_override = m
	o.position = pos
	o.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(o)
	return o


func _walk(n: Node) -> void:
	if n is Node3D:
		nodes[String(n.name)] = n
	if n is MeshInstance3D:
		# 内装どうしで影を落とす（枠・庇・脚の影）。照らすのは操縦席専用の太陽だけなので、地形の粗い影の地図には入らない
		(n as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for c in n.get_children():
		_walk(c)


func _build(visual: AircraftVisual) -> void:
	var path := "res://data/models/cockpit_%s.glb" % MODELS[type]
	if not ResourceLoader.exists(path):
		push_warning("内装がありません: " + path)
		return
	var root := (load(path) as PackedScene).instantiate()
	add_child(root)
	_walk(root)
	if not OS.get_cmdline_user_args().has("--noskin"):
		_skin(root)
	if visual.has_pilots:     # 隣・前の席の人は外形の人体を見せるので、内装の脚は隠す
		for k in nodes:
			if String(k).begins_with("passenger_") or String(k).begins_with("copilot_"):
				(nodes[k] as Node3D).visible = false
	for nm in HIDE[type]:
		var n := visual.find_child(nm, true, false)
		if n is Node3D:
			visual.hide_in_cockpit.append(n)
	if nodes.has("eye"):
		eye = (nodes.eye as Node3D).position
		visual.eye = eye
	for k in ["stick", "stick_2"]:
		if nodes.has(k):
			sticks.append(nodes[k])
	for suf in ["", "_2"]:
		if nodes.has("pedal_L" + suf):
			pedals_l.append(nodes["pedal_L" + suf])
			pedals_r.append(nodes["pedal_R" + suf])
	_shadow_proxies(visual, visual)
	_build_dials()
	_build_screens()
	_build_arm()
	_build_yaw_string()
	_build_placards()


# ---------------- 計器盤の札 ----------------
# 内装の glb の白い札（placard_*）に文字を載せる。札の板の向きはメッシュの大きさから決める
# （いちばん薄い軸＝面の向き、いちばん長い軸＝文字の横方向）ので、内装スクリプトの置き方に依らない。
const PLACARDS := {
	"glider": {"placard_speeds": "VNE 250   VRA 180\nWINCH 150   TOW 180  km/h", "placard_left": "VENT"},
	"dimona": {"placard_speeds": "VNE 261   VNO 210   VA 176  km/h", "placard_right": "MTOW 770 kg\nNO SMOKING"},
	"extra": {"placard_g": "+10 / -10 G    VNE 407 km/h"},
}

func _build_placards() -> void:
	var texts: Dictionary = PLACARDS.get(type, {})
	for nm in texts:
		var mi := nodes.get(nm) as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var bb := mi.mesh.get_aabb()
		var sz := [bb.size.x, bb.size.y, bb.size.z]
		var n_ax := 0
		var w_ax := 0
		for i in 3:
			if sz[i] < sz[n_ax]: n_ax = i
			if sz[i] > sz[w_ax]: w_ax = i
		var h_ax := 3 - n_ax - w_ax
		var rel := Transform3D.IDENTITY          # 札 → この Cockpit ノードの座標（ツリーに入る前でも使えるよう親をたどる）
		var q: Node = mi
		while q != null and q != self:
			if q is Node3D:
				rel = (q as Node3D).transform * rel
			q = q.get_parent()
		var gb := rel.basis.orthonormalized()
		var center := rel * bb.get_center()
		var eye_g := eye
		var n: Vector3 = gb[n_ax]
		if n.dot(eye_g - center) < 0.0:
			n = -n
		var up: Vector3 = gb[h_ax]
		if up.dot(Vector3.UP) < 0.0:
			up = -up
		var lb := Label3D.new()
		lb.text = texts[nm]
		lb.font_size = 48
		lb.outline_size = 0
		lb.modulate = Color(0.06, 0.06, 0.06)
		lb.shaded = false
		lb.double_sided = false
		lb.line_spacing = -6.0
		lb.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		var lines := (texts[nm] as String).count("\n") + 1
		var fw := lb.font.get_multiline_string_size(lb.text, HORIZONTAL_ALIGNMENT_CENTER, -1, 48).x if lb.font else 48.0 * 0.55 * (texts[nm] as String).length() / lines
		lb.pixel_size = minf(float(sz[h_ax]) * 0.80 / (lines * 52.0), float(sz[w_ax]) * 0.92 / maxf(fw, 1.0))
		add_child(lb)
		lb.transform = Transform3D(Basis(up.cross(n).normalized(), up, n), center + n * (float(sz[n_ax]) * 0.5 + 0.0004))


# ---------------- 丸型計器 ----------------
func _build_dials() -> void:
	var kinds := []
	var inst := []
	for nm in nodes:
		if nm.begins_with("inst_"):
			var parts: PackedStringArray = nm.split("_")
			inst.append([nodes[nm], parts[1], int(parts[2])])
			if not parts[1] in kinds:
				kinds.append(parts[1])
	faces_vp = SubViewport.new()
	faces_vp.size = Vector2i(2048, 2048)
	faces_vp.disable_3d = true
	faces_vp.transparent_bg = false
	faces_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var f := InstrumentFaces.new()
	f.kinds = kinds
	f.aircraft = type
	f.size = Vector2(2048, 2048)
	faces_vp.add_child(f)
	add_child(faces_vp)
	var tex := faces_vp.get_texture()
	var k := float(InstrumentFaces.CELL) / 2048.0
	var needle_mat := _mat(Color("#f2f0e6"), 0.5)
	needle_mat.emission_enabled = true
	needle_mat.emission = Color("#f2f0e6")
	needle_mat.emission_energy_multiplier = 0.25
	var hub_mat := _mat(Color("#101010"), 0.4)
	var glass := StandardMaterial3D.new()
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.albedo_color = Color(0.6, 0.65, 0.7, 0.07)
	glass.roughness = 0.05
	glass.metallic_specular = 1.0
	for it in inst:
		var node: Node3D = it[0]
		var kind: String = it[1]
		var d: float = it[2] * 0.001 * FACE_SCALE
		var idx := kinds.find(kind)
		var m := StandardMaterial3D.new()
		m.albedo_texture = tex
		m.uv1_scale = Vector3(k, k, 1.0)
		var cell := InstrumentFaces.cell_rect(idx)
		m.uv1_offset = Vector3(cell.position.x / 2048.0, cell.position.y / 2048.0, 0.0)
		m.roughness = 0.7
		m.metallic_specular = 0.25
		m.emission_enabled = true
		m.emission = Color.WHITE
		m.emission_texture = tex
		m.emission_energy_multiplier = 0.12
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		faces_mats.append(m)
		var q := QuadMesh.new()
		q.size = Vector2(d, d)
		_add(q, m, Vector3(0, 0, 0.0012), node)
		var gq := QuadMesh.new()
		gq.size = Vector2(d * 1.02, d * 1.02)
		_add(gq, glass, Vector3(0, 0, 0.0068), node)
		var dial := {"kind": kind, "needles": [], "d": d}
		match kind:
			"alt":
				dial.needles = [_needle(node, d * 0.42, d * 0.10, d * 0.035, needle_mat, 0.0032), _needle(node, d * 0.27, d * 0.06, d * 0.06, needle_mat, 0.0024)]
			"slip":
				dial.needles = [_plane_symbol(node, d, needle_mat)]
				var ball := _add(_sphere(d * 0.045), hub_mat, Vector3(0, -d * 0.259, 0.0025), node)
				dial.ball = ball
			_:
				dial.needles = [_needle(node, d * 0.40, d * 0.10, d * 0.04, needle_mat, 0.0028)]
		var cap := CylinderMesh.new()
		cap.top_radius = d * 0.045
		cap.bottom_radius = d * 0.05
		cap.height = 0.003
		cap.radial_segments = 16
		var hub := _add(cap, hub_mat, Vector3(0, 0, 0.0045), node)
		hub.rotation.x = PI / 2.0
		if kind == "slip":
			hub.visible = false
		dials.append(dial)
	if nodes.has("compass_card"):
		compass_card = _compass_card(nodes.compass_card, tex)
	_bake_faces()


# 文字盤を描いたら画像に写し、ミップマップを付けて差し替える（斜めや遠目でちらつかないように）
func _bake_faces() -> void:
	await RenderingServer.frame_post_draw
	if not is_instance_valid(faces_vp):
		return
	var img := faces_vp.get_texture().get_image()
	if img == null or img.is_empty():
		return
	img.generate_mipmaps()
	var it := ImageTexture.create_from_image(img)
	for m in faces_mats:
		m.albedo_texture = it
		if m.emission_enabled:
			m.emission_texture = it
	faces_vp.queue_free()
	faces_vp = null


# 根元が太く先が細い針（ローカル +Y へ伸びる。pivot をローカル Z まわりに回す）
func _needle(parent: Node3D, length: float, tail: float, w: float, m: Material, z: float) -> Node3D:
	var pv := Node3D.new()
	pv.position = Vector3(0, 0, z)
	parent.add_child(pv)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.BACK)
	var pts := [Vector2(-w * 0.5, -tail), Vector2(w * 0.5, -tail), Vector2(w * 0.28, length * 0.85), Vector2(0, length), Vector2(-w * 0.28, length * 0.85)]
	for i in [2, 1, 0, 4, 2, 0, 3, 2, 4]:
		st.add_vertex(Vector3(pts[i].x, pts[i].y, 0))
	_add(st.commit(), m, Vector3.ZERO, pv)
	return pv


# 旋回計の飛行機の印（横棒の翼と丸い胴）
func _plane_symbol(parent: Node3D, d: float, m: Material) -> Node3D:
	var pv := Node3D.new()
	pv.position = Vector3(0, d * 0.02, 0.003)
	parent.add_child(pv)
	var wing := BoxMesh.new()
	wing.size = Vector3(d * 0.62, d * 0.028, 0.0008)
	_add(wing, m, Vector3.ZERO, pv)
	var tail := BoxMesh.new()
	tail.size = Vector3(d * 0.16, d * 0.02, 0.0008)
	_add(tail, m, Vector3(0, d * 0.07, 0), pv)
	var fin := BoxMesh.new()
	fin.size = Vector3(d * 0.02, d * 0.07, 0.0008)
	_add(fin, m, Vector3(0, d * 0.05, 0), pv)
	var body := CylinderMesh.new()
	body.top_radius = d * 0.045
	body.bottom_radius = d * 0.045
	body.height = 0.0012
	body.radial_segments = 16
	var b := _add(body, m, Vector3.ZERO, pv)
	b.rotation.x = PI / 2.0
	return pv


func _sphere(r: float) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2.0
	s.radial_segments = 12
	s.rings = 8
	return s


# コンパスのカード：方位を印刷した円筒。操縦者の側（後ろ）から読むと機首方位になる（向きは instrument_faces.gd の帯と対）
func _compass_card(parent: Node3D, tex: Texture2D) -> Node3D:
	var pv := Node3D.new()
	parent.add_child(pv)
	var r := 0.024
	var h := 0.02
	var n := 72
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var v0 := InstrumentFaces.STRIP.position.y / 2048.0
	var v1 := (InstrumentFaces.STRIP.position.y + InstrumentFaces.STRIP.size.y * 0.75) / 2048.0
	for i in n:
		var a0 := PI + float(i) / n * TAU
		var a1 := PI + float(i + 1) / n * TAU
		var u0 := 1.0 - float(i) / n
		var u1 := 1.0 - float(i + 1) / n
		var p00 := Vector3(sin(a0) * r, -h / 2, -cos(a0) * r)
		var p01 := Vector3(sin(a0) * r, h / 2, -cos(a0) * r)
		var p10 := Vector3(sin(a1) * r, -h / 2, -cos(a1) * r)
		var p11 := Vector3(sin(a1) * r, h / 2, -cos(a1) * r)
		var n0 := Vector3(sin(a0), 0, -cos(a0))
		var n1 := Vector3(sin(a1), 0, -cos(a1))
		for q in [[p00, n0, Vector2(u0, v1)], [p11, n1, Vector2(u1, v0)], [p01, n0, Vector2(u0, v0)],
				[p00, n0, Vector2(u0, v1)], [p10, n1, Vector2(u1, v1)], [p11, n1, Vector2(u1, v0)]]:
			st.set_normal(q[1])
			st.set_uv(q[2])
			st.add_vertex(q[0])
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.roughness = 0.5
	m.emission_enabled = true
	m.emission = Color.WHITE
	m.emission_texture = tex
	m.emission_energy_multiplier = 0.1
	m.cull_mode = BaseMaterial3D.CULL_BACK
	faces_mats.append(m)
	_add(st.commit(), m, Vector3.ZERO, pv)
	# 基準線（オレンジの縦線）
	var lub := BoxMesh.new()
	lub.size = Vector3(0.0012, h * 1.3, 0.0012)
	var lm := _mat(Color("#ff8a20"), 0.5)
	lm.emission_enabled = true
	lm.emission = Color("#ff8a20")
	lm.emission_energy_multiplier = 0.4
	_add(lub, lm, Vector3(0, 0, r + 0.003), parent)
	return pv


# ---------------- デジタル画面 ----------------
func _build_screens() -> void:
	var items := []
	for nm in nodes:
		if nm.begins_with("scr_"):
			var parts: PackedStringArray = nm.split("_")
			var wh: PackedStringArray = parts[2].split("x")
			items.append([nodes[nm], parts[1], Vector2(float(wh[0]), float(wh[1]))])
	if items.is_empty():
		return
	# 棚詰め（幅 1024 px）
	var rects := {}
	var x := 0.0
	var y := 0.0
	var row_h := 0.0
	for it in items:
		var px: Vector2 = it[2] * (2.5 if it[1] in BIG_SCREENS else PX_PER_MM)
		if x + px.x > 1024.0:
			x = 0.0
			y += row_h
			row_h = 0.0
		rects[it[1]] = Rect2(Vector2(x, y), px)
		x += px.x
		row_h = maxf(row_h, px.y)
	var hgt := int(ceil((y + row_h) / 64.0) * 64.0)
	screens_vp = SubViewport.new()
	screens_vp.size = Vector2i(1024, hgt)
	screens_vp.disable_3d = true
	screens_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	screens = CockpitScreens.new()
	screens.rects = rects
	screens.kind = type
	screens.size = Vector2(1024, hgt)
	screens_vp.add_child(screens)
	add_child(screens_vp)
	var tex := screens_vp.get_texture()
	for it in items:
		var node: Node3D = it[0]
		var r: Rect2 = rects[it[1]]
		var m := StandardMaterial3D.new()
		m.albedo_texture = tex
		m.uv1_scale = Vector3(r.size.x / 1024.0, r.size.y / hgt, 1.0)
		m.uv1_offset = Vector3(r.position.x / 1024.0, r.position.y / hgt, 0.0)
		# 画面は自分で光る（日なたでも読める）。白黒液晶のエンジン操作盤だけは光を受ける
		if it[1] == "engine":
			m.roughness = 0.6
			m.metallic_specular = 0.2
		else:
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.albedo_color = Color(0.92, 0.92, 0.92)
		var size_m: Vector2 = it[2] * 0.001
		var q := QuadMesh.new()
		if it[1] in ["lxvario", "flarm"]:
			size_m *= FACE_SCALE
		q.size = size_m
		var mi := _add(q, m, Vector3(0, 0, 0.0012 if it[1] in ["lxvario", "flarm"] else 0.0005), node)
		if it[1] in ["lxvario", "flarm"]:
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			m.alpha_scissor_threshold = 0.5
			mi.mesh = _disc(size_m.x * 0.5)


# 丸い画面用の円板（UV は外接する四角と同じ）
func _disc(r: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.BACK)
	var n := 40
	for i in n:
		var a0 := float(i) / n * TAU
		var a1 := float(i + 1) / n * TAU
		for p in [Vector2.ZERO, Vector2(cos(a1), sin(a1)), Vector2(cos(a0), sin(a0))]:
			st.set_uv(Vector2(0.5 + p.x * 0.5, 0.5 - p.y * 0.5))
			st.add_vertex(Vector3(p.x * r, p.y * r, 0))
	return st.commit()


# ---------------- 腕とヨーストリング ----------------
func _build_arm() -> void:
	var suit := _mat(Color(0.045, 0.06, 0.10).linear_to_srgb(), 0.9)   # 内装の glb の suit と同じ色
	var skin := _mat(Color8(0xd9, 0xb5, 0x9a), 0.7)
	hand = _add(_sphere(1.0), skin, Vector3.ZERO)
	hand.scale = Vector3(0.042, 0.05, 0.045)
	var c := CylinderMesh.new()
	c.top_radius = 0.042
	c.bottom_radius = 0.034
	c.height = 1.0
	c.radial_segments = 14
	arm = _add(c, suit, Vector3.ZERO)


func _build_yaw_string() -> void:
	yaw = Node3D.new()
	yaw.position = YAW_STRING[type]
	add_child(yaw)
	yaw.visible = type in ["glider", "dimona"]   # グライダーとモーターグライダーだけ（ほかは滑り計の玉を見る）
	var red := StandardMaterial3D.new()
	red.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	red.albedo_color = Color8(0xd8, 0x34, 0x2a)
	var b := BoxMesh.new()
	b.size = Vector3(0.004, 0.0012, 0.1)
	_add(b, red, Vector3(0, 0, 0.055), yaw)
	var tape := StandardMaterial3D.new()
	tape.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tape.albedo_color = Color8(0xbf, 0xbf, 0xb8)
	var t := BoxMesh.new()
	t.size = Vector3(0.012, 0.002, 0.012)
	_add(t, tape, Vector3(0, -0.001, 0), yaw)


# Y 軸を dir に向ける回転
static func _basis_y_to(dir: Vector3) -> Basis:
	var axis := Vector3.UP.cross(dir)
	if axis.length() < 1e-6:
		return Basis.IDENTITY if dir.y > 0.0 else Basis(Vector3.RIGHT, PI)
	return Basis(axis.normalized(), Vector3.UP.angle_to(dir))


func _lag(key: String, v: float, tau: float, dt: float) -> float:
	if not _smooth.has(key) or dt <= 0.0:
		_smooth[key] = v
	else:
		_smooth[key] += (v - _smooth[key]) * minf(1.0, dt / tau)
	return _smooth[key]


# ---------------- 毎フレーム ----------------
func animate(s: FlightModel.State, dt: float, alt: float) -> void:
	if not visible or hand == null:
		return
	for st in sticks:
		st.rotation = Vector3(s.elevator * 0.22, 0.0, -s.aileron * 0.25)
	for p in pedals_l:
		p.rotation.x = s.rudder * 0.22
	for p in pedals_r:
		p.rotation.x = -s.rudder * 0.22
	if nodes.has("brake_lever"):
		nodes.brake_lever.rotation.x = s.brake * 0.6
	if nodes.has("trim_lever"):
		nodes.trim_lever.rotation.x = clampf((s.trim - s.a.trim) * 0.03, -0.4, 0.4)
	if nodes.has("throttle"):
		nodes.throttle.rotation.x = -s.throttle * 0.8 + 0.4
	if nodes.has("gear_lever"):
		nodes.gear_lever.rotation.x = (0.5 if s.gear_up else -0.3)
	# 右腕：肩からグリップへ
	if nodes.has("grip_R") and nodes.has("shoulder_R"):
		var grip := to_local((nodes.grip_R as Node3D).global_position)
		var sh := to_local((nodes.shoulder_R as Node3D).global_position)
		hand.position = grip + Vector3(0.012, 0.0, 0.008)
		var d := grip - sh
		arm.basis = _basis_y_to(d.normalized()) * Basis.from_scale(Vector3(1.0, maxf(0.05, d.length() - 0.03), 1.0))
		arm.position = sh + d * 0.5 - d.normalized() * 0.015
	# ヨーストリング：横滑りすると尾は風下側へ流れる。低速ではキャノピーに張り付いたまま少しよれる
	yaw.rotation.y = s.beta * 5.0 + (0.0 if s.on_ground else sin(s.time * 13.0) * 0.04 + sin(s.time * 31.0) * 0.015)
	if s.airspeed < 8.0:
		yaw.rotation.y = 0.5 * sin(s.time * 0.7 + 1.0) * (1.0 - s.airspeed / 8.0)
	_update_engine(s, dt)
	_update_dials(s, dt, alt)
	if screens:
		screens.avg += (s.te - screens.avg) * minf(1.0, dt / 20.0)
		_timer += dt
		if _timer >= 0.1 or dt <= 0.0:
			_timer = 0.0
			screens.s = s
			screens.alt = alt
			screens.queue_redraw()
			screens_vp.render_target_update_mode = SubViewport.UPDATE_ONCE


# エンジンの油温・シリンダー温度（エンジンをかけると数分で暖まる）
func _update_engine(s: FlightModel.State, dt: float) -> void:
	var oil_t := 92.0 + 10.0 * s.throttle if s.engine_on else 15.0
	var cht_t := 95.0 + 20.0 * s.throttle if s.engine_on else 15.0
	_oil += (oil_t - _oil) * minf(1.0, dt / 120.0)
	_cht += (cht_t - _cht) * minf(1.0, dt / 60.0)


func _update_dials(s: FlightModel.State, dt: float, alt: float) -> void:
	if dt > 0.0:
		var dh := wrapf(s.heading - _prev_heading, -PI, PI)
		_turn += (rad_to_deg(dh) / dt - _turn) * minf(1.0, dt / 0.4)
	_prev_heading = s.heading
	for dial in dials:
		var n: Array = dial.needles
		match dial.kind:
			"asi":
				n[0].rotation.z = -deg_to_rad(InstrumentFaces.angle("asi", _lag("asi", s.ias * 3.6, 0.12, dt), type))
			"alt":
				var a := _lag("alt", alt, 0.15, dt)
				n[0].rotation.z = -deg_to_rad(InstrumentFaces.angle("alt", a))
				n[1].rotation.z = -deg_to_rad(a / 10000.0 * 360.0)
			"vario":
				n[0].rotation.z = -deg_to_rad(InstrumentFaces.angle("vario", _lag("vario", s.te, 0.6, dt)))
			"rpm":
				n[0].rotation.z = -deg_to_rad(InstrumentFaces.angle("rpm", _lag("rpm", s.rpm * float(RPM_SCALE.get(type, 1.0)), 0.2, dt), type))
			"map":
				var mp := lerpf(12.0, 28.0, s.throttle) if s.engine_on else 29.9 - s.y * 0.0011
				n[0].rotation.z = -deg_to_rad(InstrumentFaces.angle("map", _lag("map", mp, 0.3, dt)))
			"oilt":
				n[0].rotation.z = -deg_to_rad(InstrumentFaces.angle("oilt", _oil))
			"cht":
				n[0].rotation.z = -deg_to_rad(InstrumentFaces.angle("cht", _cht))
			"fuel":
				n[0].rotation.z = -deg_to_rad(InstrumentFaces.angle("fuel", 0.72))
			"slip":
				n[0].rotation.z = -deg_to_rad(clampf(_turn / 3.0 * 20.0, -30.0, 30.0))
				var phi := clampf(_lag("ball", -s.beta * 4.0, 0.25, dt), -0.28, 0.28)
				var d: float = dial.d
				dial.ball.position = Vector3(sin(phi) * d * 0.68, d * 0.423 - cos(phi) * d * 0.68, 0.0025)
	if compass_card:
		# カードは揺れて遅れて追いつく（液体の中で振れる）
		if dt > 0.0:
			var target := wrapf(s.bank * 0.15, -PI, PI)
			_compass_v += ((target - _compass_swing) * 30.0 - _compass_v * 6.0) * dt
			_compass_swing += _compass_v * dt
		compass_card.rotation.y = s.heading + _compass_swing


# 頭の揺れ：荷重で沈み、失速のバフェットと地上滑走で震える（機体座標の位置ずれ [m]）
func head_offset(s: FlightModel.State) -> Vector3:
	var t := s.time
	var shake := minf(1.0, s.stall * 2.0) * 0.006 + (minf(1.0, Vector2(s.vx, s.vz).length() / 20.0) * 0.004 if s.on_ground else 0.0)
	return Vector3(sin(t * 37.0) * shake, -clampf((s.g - 1.0) * 0.025, -0.03, 0.05) + sin(t * 53.0) * shake, 0.0)
