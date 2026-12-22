# 機体の見た目：Blender 製の glTF（godot/data/models）を読み、舵面・エアブレーキ・車輪・プロペラを動かす。
# 部品の名前と動かし方は src/aircraft/gltf-models.js と同じ（blender/README.md の決まり）。
class_name AircraftVisual
extends Node3D

var ailerons: Array[Node3D] = []
var brakes: Array[Node3D] = []
var wheels: Array[Node3D] = []
var elevators: Array[Node3D] = []
var rudders: Array[Node3D] = []
var props: Array[Node3D] = []
var flaps: Array[Node3D] = []
var gears: Array[Node3D] = []
# 引き込み脚の付け根のノードを引き込むときの回転（ローカル X まわり [rad]）。Blender のスクリプトの gear_node と同じ値
const GEAR_SWING := {"gear_main_L": 1.55, "gear_main_R": 1.55, "gear_nose": -1.62}
const GEAR_SWING_BY_MODEL := {"hondajet": {"gear_main_L": 1.50, "gear_main_R": 1.50, "gear_nose": 1.60}}
var gear_swing := GEAR_SWING
var _gear_k := 0.0                        # 0＝出ている、1＝引き込んだ
var eye := Vector3(0, 0.5, -2.55)        # 操縦席の目の位置（機体座標）
var tow_hook := Vector3(0, -0.36, -3.55)
var panel := Vector3.ZERO               # 計器盤の位置（glTF に panel があれば）
var _rest := {}                          # 部品の初期の姿勢
func _shadow_only(n: Node, on: bool) -> void:
	if n is GeometryInstance3D:
		var g := n as GeometryInstance3D
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if on else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		g.layers = (1 | Cockpit.LAYER) if on else 1
	for c in n.get_children():
		_shadow_only(c, on)


# 主翼のしなり：骨 wing_L_0..3 / wing_R_0..3（根元→翼端）。静止形は 1 g 飛行のたわみ込み
var skeleton: Skeleton3D
var wing_bones := []                     # [[L0..L3], [R0..R3]] の骨番号
var wing_joints := PackedFloat32Array()  # 根元・継ぎ目・翼端の翼幅方向の位置 |x| [m]
var flex_per_g := 0.34                   # 荷重 1 g あたりの翼端のたわみ [m]
var flex_hz := 2.2                       # 主翼の 1 次曲げの固有振動数 [Hz]
var _flex := 1.0                         # いまの「翼が感じている荷重」[g]
var _flex_v := 0.0
var _flex_started := false
var self_pilot: Node3D                   # 室内ビューで隠す自分（前席・左席）
var has_pilots := false                  # 人体のパイロット（pilots_<機体>.glb）を乗せたか
var hide_in_cockpit: Array[Node3D] = []
# 胴体の面がそのまま窓の機体（ホンダジェット）：室内ビューでは胴体の裏面を描かない。窓の縁は面の大きさのギザギザなので、
# 裏から見えると内装の窓枠（cockpit_*.glb の window_trim）の内側にはみ出して見える
var _body_window_meshes: Array[MeshInstance3D] = []
var _culled := {}                        # [胴体, 面番号] → 裏面を描かない材質
var _cockpit_view := false
var _brake_k := 0.0
# 尾輪式（Extra）：地上では尾が下がる。主輪の接地点を軸に機首上げで見せ、速度が付くと尾が上がる
var ground_pitch := 0.0
var main_contact := Vector3.ZERO
var _tail_k := 0.0
# 回っているプロペラ：羽根を隠して半透明の円板（実際の目に見える残像）に
var prop_discs: Array[MeshInstance3D] = []
var prop_blades: Array[Node3D] = []


static func create(model: String, quality: int) -> AircraftVisual:
	var v := AircraftVisual.new()
	v.name = model
	var file := "res://data/models/%s%s.glb" % [model, "" if quality > 0 else "_lod1"]
	var scene: PackedScene = load(file)
	var root := scene.instantiate()
	v.add_child(root)
	if quality > 0:
		v.has_pilots = v._seat_pilots(root, model)
	v._collect(root)
	v._setup_wing(model)
	v._setup_prop_discs()
	v.gear_swing = GEAR_SWING_BY_MODEL.get(model, GEAR_SWING)
	if model == "shinden":
		v._matte_paint(root, 0.15)
	if model == "extra_330":
		v.ground_pitch = 0.20
		v.main_contact = Vector3(0, -1.12, -0.92)
		var p2 := v.find_child("pilot_2", true, false)   # 曲技機は 1 人で飛ぶ（前席は空席）
		if p2 is Node3D:
			p2.visible = false
	return v


# 濃い色のつや消し塗装（震電）：浅い角度から見たとき空の映り込みで白っぽく見えないよう、塗装面の鏡面反射を弱める。
# 塗装が剥げた地金（metallic）の光り方は変わらない
func _matte_paint(n: Node, specular: float) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var mesh := (n as MeshInstance3D).mesh
		for i in mesh.get_surface_count():
			var m := mesh.surface_get_material(i) as BaseMaterial3D
			if m != null and m.resource_name.contains("airframe"):
				m.metallic_specular = specular
	for c in n.get_children():
		_matte_paint(c, specular)


# 操縦席の人：機体の glb の簡単な人形（pilot_1・pilot_2 の下の胴と頭）を、
# blender/pilots.py が作った人体（MakeHuman、CC0）に差し替える。ノードの位置は同じなので子だけ入れ替える
func _seat_pilots(root: Node, model: String) -> bool:
	var path := "res://data/models/pilots_%s.glb" % model
	if not ResourceLoader.exists(path):
		return false
	var src := (load(path) as PackedScene).instantiate()
	var done := false
	for nm in ["pilot_1", "pilot_2"]:
		var dst := root.find_child(nm, true, false)
		var fig := src.find_child(nm, true, false)
		if dst == null or fig == null:
			continue
		for c in dst.get_children():
			dst.remove_child(c)
			c.free()
		for c in fig.get_children():
			c.owner = null
			for d in c.find_children("*", "", true, false):
				d.owner = null
			fig.remove_child(c)
			dst.add_child(c)
		done = true
	src.free()
	return done


func _setup_wing(model: String) -> void:
	if model == "super_dimona":
		wing_joints = PackedFloat32Array([0.40, 3.15, 4.40, 7.70, 8.12])
		flex_per_g = 0.08
		flex_hz = 3.5
	else:
		wing_joints = PackedFloat32Array([0.10, 3.30, 6.05, 9.55, 9.96])
	if skeleton == null:
		return
	for side in ["L", "R"]:
		var ids := []
		for i in 4:
			ids.append(skeleton.find_bone("wing_%s_%d" % [side, i]))
		if -1 in ids:
			wing_bones.clear()
			return
		wing_bones.append(ids)


func _collect(n: Node) -> void:
	var nm := String(n.name).trim_suffix("_LOD1")
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		# 外から黒く見える濃い窓ガラス（ホンダジェット）は表側だけ描く：室内からは素通しで外が見える
		var mesh := (n as MeshInstance3D).mesh
		for i in mesh.get_surface_count():
			var m := mesh.surface_get_material(i) as BaseMaterial3D
			if m != null and m.resource_name.begins_with("canopy_glass") and m.albedo_color.a > 0.6:
				m.cull_mode = BaseMaterial3D.CULL_BACK
				if nm == "fuselage" and not n in _body_window_meshes:
					_body_window_meshes.append(n)
	if n is Node3D:
		var n3 := n as Node3D
		if nm in ["aileron_L", "aileron_R"]:
			ailerons.append(n3)
		elif nm in ["airbrake_L", "airbrake_R"]:
			brakes.append(n3)
		elif nm.begins_with("wheel_") and not nm.ends_with("_hub"):
			wheels.append(n3)
		elif nm == "prop":
			props.append(n3)
		elif nm == "elevator":
			elevators.append(n3)
		elif nm.begins_with("rudder"):
			rudders.append(n3)
		elif nm.begins_with("flap_"):
			flaps.append(n3)
		elif nm.begins_with("gear_main_") or nm == "gear_nose":
			gears.append(n3)
		elif nm == "eye_front" or nm == "eye_left":
			eye = n3.position
		elif nm == "pilot_1":
			self_pilot = n3
		elif nm.begins_with("panel_hood"):
			hide_in_cockpit.append(n3)   # 室内ビューでは cockpit.gd の計器盤と庇を使う
		elif nm == "panel":
			panel = n3.position
		elif nm == "tow_hook":
			tow_hook = n3.position
		_rest[n3] = n3.transform
	if n is Skeleton3D and skeleton == null:
		skeleton = n
	if n is MeshInstance3D:
		(n as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for c in n.get_children():
		_collect(c)


# 飛行状態（FlightModel.State）に合わせて置き、舵面を動かす
func apply(s: FlightModel.State, dt: float) -> void:
	position = Vector3(s.x, s.y, s.z)
	basis = Basis.from_euler(Vector3(s.pitch, -s.heading, -s.bank), EULER_ORDER_YXZ)
	if ground_pitch > 0.0:
		var gs := sqrt(s.vx * s.vx + s.vz * s.vz)
		var k := clampf((24.0 - gs) / 10.0, 0.0, 1.0) if s.on_ground else 0.0
		_tail_k = k if dt <= 0.0 else _tail_k + (k - _tail_k) * minf(1.0, dt * 2.5)
		if _tail_k > 0.001:
			var r := Basis(Vector3.RIGHT, ground_pitch * _tail_k)
			position += basis * (main_contact - r * main_contact)
			basis = basis * r
	for a in ailerons:
		var side := 1.0 if a.name.begins_with("aileron_L") else -1.0
		var t: Transform3D = _rest[a]
		a.transform = Transform3D(t.basis * Basis(Vector3.RIGHT, -s.aileron * 0.35 * side), t.origin)
	for e in elevators:
		var t: Transform3D = _rest[e]
		e.transform = Transform3D(t.basis * Basis(Vector3.RIGHT, s.elevator * 0.35), t.origin)
	for r in rudders:
		var t: Transform3D = _rest[r]
		r.transform = Transform3D(t.basis * Basis(Vector3.UP, -s.rudder * 0.45), t.origin)
	_brake_k += (s.brake - _brake_k) * minf(1.0, dt * 3.0)   # 開き具合に合わせて板がせり出す
	for f in flaps:
		var t: Transform3D = _rest[f]
		f.transform = Transform3D(t.basis * Basis(Vector3.RIGHT, _brake_k * 0.70), t.origin)
	# 引き込み脚：約 6 秒で出し入れ（メニューでは今の状態にすぐ合わせる）
	var gk := 1.0 if s.gear_up else 0.0
	_gear_k = gk if dt <= 0.0 else move_toward(_gear_k, gk, dt / 6.0)
	for g in gears:
		var t: Transform3D = _rest[g]
		var sw: float = gear_swing.get(String(g.name).trim_suffix("_LOD1"), 0.0)
		g.transform = Transform3D(t.basis * Basis(Vector3.RIGHT, sw * smoothstep(0.0, 1.0, _gear_k)), t.origin)
	for b in brakes:
		var t: Transform3D = _rest[b]
		b.position = t.origin + t.basis.y * _brake_k * 0.11
	if s.on_ground:
		var spin := sqrt(s.vx * s.vx + s.vz * s.vz) * dt / 0.25
		for w in wheels:
			w.rotate_object_local(Vector3.RIGHT, -spin)
	var spinning := s.rpm > 900.0
	for p in props:
		p.rotate_object_local(Vector3.BACK, dt * s.rpm * 0.10472 * 0.35)
	for b in prop_blades:
		b.visible = not spinning
	for d in prop_discs:
		d.visible = spinning
		(d.material_override as StandardMaterial3D).albedo_color.a = clampf(0.03 + s.rpm / 60000.0, 0.04, 0.10)
	_bend_wings(s, dt)


func _setup_prop_discs() -> void:
	for p in props:
		var r := 0.0
		for c in p.get_children():
			if c is Node3D and c.name.begins_with("prop_blade"):
				prop_blades.append(c)
				for m in c.find_children("*", "MeshInstance3D", true, false) + ([c] if c is MeshInstance3D else []):
					var mi := m as MeshInstance3D
					var box := mi.get_aabb()
					var to_p := p.global_transform.affine_inverse() * mi.global_transform if p.is_inside_tree() else _rel(p, mi)
					for k in 8:
						var q: Vector3 = to_p * box.get_endpoint(k)
						r = maxf(r, Vector2(q.x, q.y).length())
		if r <= 0.1:
			continue
		var disc := CylinderMesh.new()
		disc.top_radius = r
		disc.bottom_radius = r
		disc.height = 0.004
		disc.radial_segments = 40
		disc.rings = 1
		var mat := StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.albedo_color = Color(0.22, 0.22, 0.23, 0.08)
		mat.roughness = 0.6
		var mi := MeshInstance3D.new()
		mi.name = "prop_disc"
		mi.mesh = disc
		mi.material_override = mat
		mi.rotation = Vector3(PI / 2, 0, 0)    # 円柱の軸（Y）をプロペラ軸（Z）へ
		mi.visible = false
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.add_child(mi)
		prop_discs.append(mi)


# p から見た n の変換（木に入る前でも親をたどって求める）
static func _rel(p: Node3D, n: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var cur: Node = n
	while cur and cur != p:
		if cur is Node3D:
			t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t


# 室内ビュー：自分のパイロット（頭の中にカメラが入る）と、二重になる計器盤の庇を隠す
func set_cockpit_view(on: bool) -> void:
	if self_pilot:
		# 自分の体は見せずに影だけ落とす（操縦席の専用の太陽が使う第 2 層にも入れる）：計器盤や脚に頭・肩の影が落ちる
		_shadow_only(self_pilot, on)
	for n in hide_in_cockpit:
		n.visible = not on
	if on == _cockpit_view:
		return
	_cockpit_view = on
	for mi in _body_window_meshes:
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i) as BaseMaterial3D
			if m == null or m.cull_mode == BaseMaterial3D.CULL_BACK:
				continue
			var key := [mi, i]
			if on and not _culled.has(key):
				var c := m.duplicate() as BaseMaterial3D
				c.cull_mode = BaseMaterial3D.CULL_BACK
				_culled[key] = c
			mi.set_surface_override_material(i, _culled[key] if on else null)


# 主翼のしなり：翼が支える荷重（飛行中は荷重倍数、地上では揚力が付くまで 0 g＝自重で垂れる）に、
# 1 次曲げの固有振動（ばね＋減衰）で遅れて追いつく。乱気流や引き起こしでは翼端が揺れる。
# たわみの形は根元からの距離の 2 乗（片持ち梁の近似）。骨ごとの曲げ角は、区間の平均の傾きの差。
func _bend_wings(s: FlightModel.State, dt: float) -> void:
	if wing_bones.is_empty():
		return
	var target := s.g
	if s.on_ground:
		target = clampf(pow(s.ias / 22.0, 2.0), 0.0, 1.0)
	target = clampf(target, -2.0, 6.0)
	if dt <= 0.0 or not _flex_started:
		# メニュー（駐機中）や飛び始め：揺れずにその形へ
		_flex = target
		_flex_v = 0.0
		_flex_started = dt > 0.0
	var w := TAU * flex_hz
	var steps := maxi(1, ceili(dt / 0.01))
	var h := minf(dt, 0.1) / steps
	for i in steps:
		var a := w * w * (target - _flex) - 2.0 * 0.12 * w * _flex_v
		_flex_v += a * h
		_flex += _flex_v * h
	var d := flex_per_g * (_flex - 1.0)       # 静止形（1 g）からの翼端のたわみ [m]
	var root := wing_joints[0]
	var span := wing_joints[4] - root
	var prev := 0.0
	for k in 4:
		var x0 := wing_joints[k] - root
		var x1 := wing_joints[k + 1] - root
		var slope := atan(d * (x1 * x1 - x0 * x0) / (span * span) / (x1 - x0))
		for side in 2:
			var b: int = wing_bones[side][k]
			skeleton.set_bone_pose_rotation(b, skeleton.get_bone_rest(b).basis.get_rotation_quaternion() * Quaternion(Vector3.RIGHT, slope - prev))
		prev = slope
