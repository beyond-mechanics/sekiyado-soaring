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
var eye := Vector3(0, 0.5, -2.55)        # 操縦席の目の位置（機体座標）
var tow_hook := Vector3(0, -0.36, -3.55)
var panel := Vector3.ZERO               # 計器盤の位置（glTF に panel があれば）
var _rest := {}                          # 部品の初期の姿勢
var _brake_k := 0.0


static func create(model: String, quality: int) -> AircraftVisual:
	var v := AircraftVisual.new()
	v.name = model
	var file := "res://data/models/%s%s.glb" % [model, "" if quality > 0 else "_lod1"]
	var scene: PackedScene = load(file)
	var root := scene.instantiate()
	v.add_child(root)
	v._collect(root)
	return v


func _collect(n: Node) -> void:
	var nm := String(n.name).trim_suffix("_LOD1")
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
		elif nm == "rudder":
			rudders.append(n3)
		elif nm == "eye_front" or nm == "eye_left":
			eye = n3.position
		elif nm == "panel":
			panel = n3.position
		elif nm == "tow_hook":
			tow_hook = n3.position
		_rest[n3] = n3.transform
	if n is MeshInstance3D:
		(n as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for c in n.get_children():
		_collect(c)


# 飛行状態（FlightModel.State）に合わせて置き、舵面を動かす
func apply(s: FlightModel.State, dt: float) -> void:
	position = Vector3(s.x, s.y, s.z)
	basis = Basis.from_euler(Vector3(s.pitch, -s.heading, -s.bank), EULER_ORDER_YXZ)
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
	_brake_k += ((1.0 if s.brake > 0.0 else 0.0) - _brake_k) * minf(1.0, dt * 3.0)
	for b in brakes:
		var t: Transform3D = _rest[b]
		b.position = t.origin + t.basis.y * _brake_k * 0.11
	if s.on_ground:
		var spin := sqrt(s.vx * s.vx + s.vz * s.vz) * dt / 0.25
		for w in wheels:
			w.rotate_object_local(Vector3.RIGHT, -spin)
	for p in props:
		p.rotate_object_local(Vector3.BACK, dt * s.rpm * 0.10472 * 0.35)
