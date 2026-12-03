# フライト録画：手動録画（V）と直近 30 秒のリングバッファ（Shift+V）。src/sim/recorder.js と同じ形式の JSON を
# ダウンロードフォルダーに保存する（scripts/blender_import_flight.py で読み込める）。
# 座標系は Electron 版と同じ（x=東, y=上, z=南、原点は滑走路中心）。
class_name FlightRecorder
extends RefCounted

const FPS := 60.0
const CLIP_SECONDS := 30.0
const MAX_FRAMES := 30 * 60 * 60   # 30 分で止める（メモリを使い切らないよう）

var recording := false
var ring := []
var manual := []
var sim_time := 0.0
var _acc := 0.0
var rec_start := 0.0
var meta := {}


static func _r3(v: float) -> float:
	return roundf(v * 1000.0) / 1000.0


static func _r5(v: float) -> float:
	return roundf(v * 100000.0) / 100000.0


static func _vec(v: Vector3) -> Array:
	return [_r3(v.x), _r3(v.y), _r3(v.z)]


static func _quat(q: Quaternion) -> Array:
	return [_r5(q.x), _r5(q.y), _r5(q.z), _r5(q.w)]


func reset() -> void:
	recording = false
	ring.clear()
	manual.clear()
	sim_time = 0.0
	_acc = 0.0
	rec_start = 0.0


func set_info(settings: Dictionary, atmo: Atmo, sun_dir: Vector3, version: String) -> void:
	var th := []
	for t in atmo.thermals:
		th.append({"x": _r3(t.x), "z": _r3(t.z), "r": _r3(t.r), "w": _r3(t.w)})
	meta = {
		"appVersion": version,
		"environment": {
			"timeOfDay": float(settings.hour), "visibility": 60000,
			"windDir": float(settings.wind_dir), "windSpeed": float(settings.wind_speed),
			"sunDir": [_r5(sun_dir.x), _r5(sun_dir.y), _r5(sun_dir.z)], "cloudBase": atmo.cloud_base,
			"thermals": th,
		},
		"aircraft": {"type": settings.aircraft, "mode": settings.mode},
	}


func start() -> void:
	manual.clear()
	recording = true
	rec_start = sim_time


func stop() -> Variant:
	recording = false
	var p = payload(manual)
	manual = []
	return p


func duration() -> float:
	return maxf(0.0, sim_time - rec_start) if recording else 0.0


# 毎フレーム（飛行中・一時停止していないとき）呼ぶ。描画の fps に関係なく約 1/60 秒ごとに 1 コマ記録する
func capture(dt: float, camera: Camera3D, cam_mode: int, plane: Node3D, s: FlightModel.State, agl: float, tow_node: Node3D, tow_attached: bool) -> void:
	sim_time += dt
	_acc += dt
	var step := 1.0 / FPS
	if _acc < step:
		return
	_acc = minf(_acc - step, step)
	var f := {
		"t": _r3(sim_time),
		"cam": {"pos": _vec(camera.global_position), "quat": _quat(camera.global_basis.get_rotation_quaternion()), "fov": _r3(camera.fov), "mode": cam_mode},
		"plane": {
			"pos": _vec(plane.global_position), "quat": _quat(plane.global_basis.get_rotation_quaternion()),
			"airspeed": _r3(s.airspeed), "agl": _r3(agl), "te": _r3(s.te), "rpm": roundi(s.rpm),
			"aileron": _r3(s.aileron), "elevator": _r3(s.elevator), "rudder": _r3(s.rudder), "brake": _r3(s.brake), "onGround": s.on_ground,
		},
		"tow": {"pos": _vec(tow_node.global_position), "quat": _quat(tow_node.global_basis.get_rotation_quaternion()), "attached": tow_attached} if tow_node.visible else null,
	}
	ring.append(f)
	var drop := 0
	while drop < ring.size() - 2 and ring[drop].t < sim_time - CLIP_SECONDS:
		drop += 1
	if drop > 0:
		ring = ring.slice(drop)
	if recording:
		manual.append(f)
		if manual.size() >= MAX_FRAMES:
			recording = false   # 呼び出し側が stop() で保存する


func clip(seconds := CLIP_SECONDS) -> Variant:
	if ring.is_empty():
		return null
	var cutoff: float = ring[-1].t - seconds
	return payload(ring.filter(func(f): return f.t >= cutoff))


func payload(frames: Array) -> Variant:
	if frames.size() < 2:
		return null
	var t0: float = frames[0].t
	var out := []
	for f in frames:
		var g: Dictionary = f.duplicate()
		g.t = _r3(f.t - t0)
		out.append(g)
	return {
		"schemaVersion": 1,
		"appVersion": meta.get("appVersion", ""),
		"recordedAt": Time.get_datetime_string_from_system(true) + "Z",
		"origin": {"lat": 36.0157, "lon": 139.8166, "axes": "three.js: x=east, y=up, z=south (north = -z); meters"},
		"fps": FPS,
		"duration": _r3(frames[-1].t - t0),
		"environment": meta.get("environment", {}),
		"aircraft": meta.get("aircraft", {}),
		"frames": out,
	}


# ダウンロードフォルダーに保存して、保存先を返す（失敗は ""）
static func save(p: Variant, kind: String) -> String:
	if p == null:
		return ""
	var dir := OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
	if dir == "" or not DirAccess.dir_exists_absolute(dir):
		dir = OS.get_user_data_dir()
	var d := Time.get_datetime_dict_from_system()
	var name := "sekiyado_%s_%04d%02d%02d_%02d%02d%02d.json" % [kind, d.year, d.month, d.day, d.hour, d.minute, d.second]
	var path := dir.path_join(name)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(JSON.stringify(p))
	f.close()
	return path
