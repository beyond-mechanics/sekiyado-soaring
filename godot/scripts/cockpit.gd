# コックピット（室内ビュー）：計器盤（丸型計器とデジタル昇降計）、グレアシールド、操縦桿・エアブレーキレバー・トリム・
# 曳航索の離脱ノブ（モーターグライダーはスロットル）、キャノピーの縁、自分の脚と右腕、ヨーストリング。
# src/ui/cockpit.js の移植。座標は機体基準（x = 右, y = 上, -z = 前）で、three.js 版と同じ数字をそのまま使う。
# 計器盤は SubViewport の中の 2D 描画（Panel2D）を板に貼る。描き直しは 0.1 秒ごと。
class_name Cockpit
extends Node3D

const LAYOUT := {
	"glider": {"width": 0.52, "panel": Vector3(0, 0.34, -3.02), "hip": Vector3(0, -0.12, -2.42), "stick": Vector3(0, -0.24, -2.8), "feet": -3.28,
		"sill": [0.29, 0.22, -3.25, -2.05], "brake": Vector3(-0.245, 0.06, -2.62), "trim": Vector3(-0.225, -0.02, -2.42), "release": Vector3(-0.12, 0.14, -2.96), "yaw": Vector3(0, 0.63, -2.98)},
	"dimona": {"width": 0.6, "panel": Vector3(0, 0.47, -1.5), "panel_x": -0.14, "panel_drop": 0.07, "housing": 0.98, "hip": Vector3(-0.3, 0.02, -0.78), "stick": Vector3(-0.3, -0.1, -1.18), "feet": -1.72,
		"sill": [0.6, 0.4, -1.65, -0.4], "brake": Vector3(0.0, 0.25, -1.05), "throttle": Vector3(0.0, 0.3, -1.3), "yaw": Vector3(-0.3, 0.86, -1.42)},
}
const W := 1024
const H := 440

var type := "glider"
var eye := Vector3.ZERO
var stick: Node3D
var brake: Node3D
var trim: Node3D
var throttle: Node3D
var hand: MeshInstance3D
var arm: MeshInstance3D
var shoulder := Vector3.ZERO
var yaw: Node3D
var viewport: SubViewport
var face2d: Panel2D
var _timer := 0.0
var _mats := {}


static func create(visual: AircraftVisual, kind: String) -> Cockpit:
	var c := Cockpit.new()
	c.name = "Cockpit"
	c.type = kind
	c.eye = visual.eye
	c.visible = false
	visual.add_child(c)
	c._build(visual.panel if visual.panel != Vector3.ZERO else LAYOUT[kind].panel)
	return c


func _mat(col: Color, rough := 0.8, metal := 0.0) -> StandardMaterial3D:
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


func _box(x: float, y: float, z: float) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = Vector3(x, y, z)
	return b


func _cyl(top: float, bottom: float, h: float, seg := 12) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = top
	c.bottom_radius = bottom
	c.height = h
	c.radial_segments = seg
	c.rings = 1
	return c


func _sphere(r: float) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2.0
	s.radial_segments = 12
	s.rings = 8
	return s


# three.js の CapsuleGeometry(r, length) は半球を除いた長さ。Godot の CapsuleMesh は全長
func _capsule(r: float, length: float) -> CapsuleMesh:
	var c := CapsuleMesh.new()
	c.radius = r
	c.height = length + 2.0 * r
	c.radial_segments = 10
	c.rings = 4
	return c


func _build(panel_pos: Vector3) -> void:
	var L: Dictionary = LAYOUT[type]
	var M := {
		"dark": _mat(Color8(0x1c, 0x1f, 0x22), 0.7), "panel": _mat(Color8(0x2a, 0x2e, 0x31), 0.85), "gel": _mat(Color8(0xb9, 0xbd, 0xbd), 0.5),
		"black": _mat(Color8(0x11, 0x12, 0x14), 0.5), "blue": _mat(Color8(0x2f, 0x62, 0xc9), 0.4), "green": _mat(Color8(0x3a, 0x9a, 0x4a), 0.4),
		"yellow": _mat(Color8(0xe8, 0xc2, 0x2a), 0.4), "red": _mat(Color8(0xc8, 0x3a, 0x2c), 0.5), "metal": _mat(Color8(0xa9, 0xae, 0xb2), 0.3, 0.8),
		"suit": _mat(Color8(0x2b, 0x3a, 0x52), 0.9), "shoe": _mat(Color8(0x2a, 0x25, 0x22), 0.8), "skin": _mat(Color8(0xd9, 0xb5, 0x9a), 0.7),
	}
	_mats = M
	var width: float = L.width
	var height := width * H / W
	var px: float = L.get("panel_x", 0.0)
	var housing: float = L.get("housing", width)

	# ---- 計器盤（2D で描いて板に貼る）
	viewport = SubViewport.new()
	viewport.size = Vector2i(W, H)
	viewport.transparent_bg = false
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	viewport.disable_3d = true
	face2d = Panel2D.new()
	face2d.kind = type
	face2d.size = Vector2(W, H)
	viewport.add_child(face2d)
	add_child(viewport)
	var face := Node3D.new()
	face.position = panel_pos + Vector3(px, -float(L.get("panel_drop", 0.03)), 0.0)
	face.rotation.x = -0.35
	add_child(face)
	var pm := StandardMaterial3D.new()
	pm.albedo_texture = viewport.get_texture()
	pm.roughness = 0.55
	pm.emission_enabled = true
	pm.emission_texture = viewport.get_texture()
	pm.emission_energy_multiplier = 0.22
	var quad := QuadMesh.new()
	quad.size = Vector2(width, height)
	_add(quad, pm, Vector3(0, 0, 0.001), face)
	# 計器盤の箱（並列複座は両席にまたがる幅）
	_add(_box(housing + 0.03, height + 0.03, 0.1), M.panel, Vector3(-px, 0, -0.052), face)
	# グレアシールド（計器盤の上の庇）
	var hood := _add(_cyl(0.05, 0.05, housing + 0.04, 20), M.dark, Vector3(-px, height / 2.0 + 0.012, -0.07), face)   # 計器の上端が隠れないよう three.js 版より少し上
	hood.rotation.z = PI / 2.0
	hood.scale = Vector3(0.6, 1.0, 2.0)
	_add(_box(housing + 0.04, 0.01, 0.02), M.black, Vector3(-px, height / 2.0 + 0.004, 0.025), face)
	# 方位磁石（グレアシールドの上、中央）
	var compass := _add(_cyl(0.028, 0.03, 0.04, 16), M.black, Vector3(0, height / 2.0 + 0.045, -0.06), face)
	compass.rotation.x = PI / 2.0
	# 曳航索の離脱ノブ（黄）
	if L.has("release"):
		_add(_sphere(0.018), M.yellow, L.release)

	# ---- キャノピーの縁（両側の白いゲルコート）と側面のポケット
	var sill: Array = L.sill
	var sx: float = sill[0]
	var sy: float = sill[1]
	var sz0: float = sill[2]
	var sz1: float = sill[3]
	for side in [-1.0, 1.0]:
		_add(_box(0.03, 0.02, sz1 - sz0), M.gel, Vector3(side * sx, sy, (sz0 + sz1) / 2.0))
		_add(_box(0.02, 0.14, (sz1 - sz0) * 0.6), M.dark, Vector3(side * (sx - 0.03), sy - 0.09, (sz0 + sz1) / 2.0 + 0.1))

	# ---- 操縦桿：付け根を中心に、ピッチで前後、ロールで左右に倒れる
	stick = Node3D.new()
	stick.position = L.stick
	add_child(stick)
	_add(_cyl(0.011, 0.014, 0.42, 10), M.metal, Vector3(0, 0.21, 0), stick)
	_add(_capsule(0.02, 0.09), M.black, Vector3(0, 0.47, 0), stick)
	_add(_box(0.012, 0.018, 0.01), M.red, Vector3(0, 0.5, -0.02), stick)
	_add(_cyl(0.05, 0.06, 0.02, 14), M.black, Vector3(0, 0.01, 0), stick)

	# ---- エアブレーキレバー（青）、トリム（緑）、スロットル（モーターグライダー）
	brake = _lever(L.brake, M.blue, 0.16)
	trim = _lever(L.trim, M.green, 0.1) if L.has("trim") else null
	throttle = _lever(L.throttle, M.black, 0.12) if L.has("throttle") else null

	# ---- 自分の脚（膝を立ててペダルへ）と右腕（操縦桿を握る）
	var hip0: Vector3 = L.hip
	var feet: float = L.feet
	for side in [-1.0, 1.0]:
		var hip := Vector3(hip0.x + side * 0.1, hip0.y, hip0.z)
		var knee := Vector3(hip0.x + side * 0.13, hip0.y + 0.2, (hip0.z + feet) / 2.0 - 0.02)
		var foot := Vector3(hip0.x + side * 0.13, hip0.y - 0.04, feet)
		_limb(hip, knee, 0.065, M.suit)
		_limb(knee, foot, 0.055, M.suit)
		_add(_box(0.09, 0.1, 0.2), M.shoe, Vector3(foot.x, foot.y + 0.02, foot.z - 0.05))
	shoulder = Vector3(hip0.x + 0.17, eye.y - 0.24, eye.z + 0.06)
	hand = _add(_sphere(0.035), M.skin, Vector3.ZERO)
	arm = _add(_cyl(0.04, 0.036, 1.0, 10), M.suit, Vector3.ZERO)

	# ---- ヨーストリング：キャノピー前方の外側に貼った赤い毛糸
	yaw = Node3D.new()
	yaw.position = L.yaw
	add_child(yaw)
	var red := StandardMaterial3D.new()
	red.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	red.albedo_color = Color8(0xd8, 0x34, 0x2a)
	_add(_box(0.004, 0.0012, 0.1), red, Vector3(0, 0, 0.055), yaw)
	var tape := StandardMaterial3D.new()
	tape.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tape.albedo_color = Color8(0xbf, 0xbf, 0xb8)
	_add(_box(0.012, 0.002, 0.012), tape, Vector3(0, -0.001, 0), yaw)


func _lever(pos: Vector3, m: Material, length: float) -> Node3D:
	var pv := Node3D.new()
	pv.position = pos
	add_child(pv)
	_add(_cyl(0.006, 0.006, length, 6), _mats.metal, Vector3(0, length / 2.0, 0), pv)
	_add(_sphere(0.02), m, Vector3(0, length, 0), pv)
	return pv


func _limb(a: Vector3, b: Vector3, r: float, m: Material) -> void:
	var o := _add(_capsule(r, maxf(0.01, a.distance_to(b) - 2.0 * r)), m, (a + b) * 0.5)
	o.basis = _basis_y_to((b - a).normalized())


# Y 軸を dir に向ける回転
static func _basis_y_to(dir: Vector3) -> Basis:
	var axis := Vector3.UP.cross(dir)
	if axis.length() < 1e-6:
		return Basis.IDENTITY if dir.y > 0.0 else Basis(Vector3.RIGHT, PI)
	return Basis(axis.normalized(), Vector3.UP.angle_to(dir))


# 毎フレーム：操縦桿・レバー・腕・ヨーストリング。0.1 秒ごとに計器を描き直す
func animate(s: FlightModel.State, dt: float, alt: float) -> void:
	if not visible:
		return
	stick.rotation = Vector3(s.elevator * 0.22, 0.0, -s.aileron * 0.25)
	var grip := stick.position + Basis.from_euler(stick.rotation) * Vector3(0, 0.46, 0)
	hand.position = grip
	var d := grip - shoulder
	arm.basis = _basis_y_to(d.normalized()) * Basis.from_scale(Vector3(1.0, d.length(), 1.0))
	arm.position = shoulder + d * 0.5
	brake.rotation.x = s.brake * 0.9
	if trim:
		trim.rotation.x = (s.trim - s.a.trim) * 0.04
	if throttle:
		throttle.rotation.x = -s.throttle * 0.9 + 0.45
	# ヨーストリング：横滑りすると尾は風下側へ流れる。低速ではキャノピーに張り付いたまま少しよれる
	yaw.rotation.y = s.beta * 5.0 + (0.0 if s.on_ground else sin(s.time * 13.0) * 0.04 + sin(s.time * 31.0) * 0.015)
	if s.airspeed < 8.0:
		yaw.rotation.y = 0.5 * sin(s.time * 0.7 + 1.0) * (1.0 - s.airspeed / 8.0)
	face2d.avg += (s.te - face2d.avg) * minf(1.0, dt / 20.0)
	_timer += dt
	if _timer >= 0.1:
		_timer = 0.0
		face2d.s = s
		face2d.alt = alt
		face2d.queue_redraw()
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


# 頭の揺れ：荷重で沈み、失速のバフェットと地上滑走で震える（機体座標の位置ずれ [m]）
func head_offset(s: FlightModel.State) -> Vector3:
	var t := s.time
	var shake := minf(1.0, s.stall * 2.0) * 0.006 + (minf(1.0, Vector2(s.vx, s.vz).length() / 20.0) * 0.004 if s.on_ground else 0.0)
	return Vector3(sin(t * 37.0) * shake, -clampf((s.g - 1.0) * 0.025, -0.03, 0.05) + sin(t * 53.0) * shake, 0.0)
