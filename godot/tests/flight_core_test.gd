# 飛行コア（godot/core）が JS 版（src/sim）と同じ軌跡を描くかの一致テスト。
#   node godot/tests/make_reference.mjs godot/tests/build/reference   … JS 版で参照軌跡を作る
#   godot --headless --path godot -s res://tests/flight_core_test.gd -- tests/build/reference
# まとめて動かすときは godot/tests/run.sh。
extends SceneTree

const NAMES := ["glide_calm", "thermal_turn_wind", "stall", "assist_turn", "landing_rwy36", "dimona_takeoff", "extra_takeoff_dash",
	"shinden_takeoff_climb", "hondajet_takeoff_flaps", "hondajet_high_cruise", "extra_roll_loop",
	"aerotow_release", "winch_assist", "winch_manual_release", "thermal_lifecycle",
	"spin_recovery", "final_turn_spin", "spin_assist", "crosswind_landing", "hard_landing_bounce", "dimona_crosswind_landing", "ballast_glide", "wind_shear_descent"]
# 許容誤差：位置 [m]、速度 [m/s]、角度 [rad]（UE5 版の C++ と同じ基準）
const TOL_POS := 0.05
const TOL_VEL := 0.01
const TOL_ANG := 0.001


static func test_height(x: float, z: float) -> float:
	return 8.0 + 2.0 * sin(x / 300.0) * cos(z / 400.0)


func _num(s: String) -> float:
	return NAN if s == "nan" else s.to_float()


func _load_scenario(file: String) -> Dictionary:
	var f := FileAccess.open(file, FileAccess.READ)
	if f == null:
		return {}
	var sc := {"thermals": [], "segs": [], "release": -1.0, "hour": -1.0}
	while not f.eof_reached():
		var t := f.get_line().split(" ", false)
		if t.is_empty():
			continue
		var key := t[0]
		match key:
			"aircraft", "mode":
				sc[key] = t[1]
			"dt", "release", "hour":
				sc[key] = _num(t[1])
			"steps", "sampleEvery":
				sc[key] = t[1].to_int()
			"assist":
				sc.assist = t[1] == "1"
			"thermal":
				sc.thermals.append({"x": _num(t[1]), "z": _num(t[2]), "r": _num(t[3]), "w": _num(t[4]), "period": _num(t[5]), "t0": _num(t[6])})
			"atmo":
				sc.atmo = [_num(t[1]), _num(t[2]), _num(t[3]), _num(t[4]), _num(t[5])]
			"start":
				sc.start = [_num(t[1]), _num(t[2]), _num(t[3]), _num(t[4])]
				sc.on_ground = t[5] == "1"
				sc.launch = _num(t[6])
			"seg":
				var v := []
				for i in t.size() - 2:
					v.append(_num(t[i + 2]))
				while v.size() < 10:
					v.append(NAN)
				sc.segs.append({"step": t[1].to_int(), "v": v})
	return sc


func _load_csv(file: String) -> Array:
	var rows := []
	var f := FileAccess.open(file, FileAccess.READ)
	f.get_line()   # 見出し
	while not f.eof_reached():
		var line := f.get_line()
		if line.is_empty():
			continue
		var r := PackedFloat64Array()
		for c in line.split(","):
			r.append(c.to_float())
		rows.append(r)
	return rows


func _row(s: FlightModel.State) -> PackedFloat64Array:
	return PackedFloat64Array([s.time, s.x, s.y, s.z, s.vx, s.vy, s.vz, s.heading, s.bank, s.pitch, s.alpha, s.airspeed, s.te, 1.0 if s.on_ground else 0.0])


# 指数表記（例 1.2e-10）。GDScript の書式には %e が無い
func _sci(v: float) -> String:
	if v == 0.0:
		return "0"
	var e := floori(log(absf(v)) / log(10.0))
	return "%.1fe%d" % [v / pow(10.0, e), e]


func _angle_diff(a: float, b: float) -> float:
	return wrapf(a - b, -PI, PI)


func _run(dir: String, name: String) -> bool:
	var sc := _load_scenario(dir.path_join(name + ".scn"))
	if sc.is_empty():
		print("NG %s: シナリオがありません（make_reference.mjs を先に実行）" % name)
		return false
	var ref := _load_csv(dir.path_join(name + ".csv"))
	var height := Callable(self, "test_height")
	var atmo := Atmo.new({"wind_speed": sc.atmo[0], "wind_from": sc.atmo[1], "thermal_scale": sc.atmo[2], "turbulence": sc.atmo[3],
		"cloud_base": sc.atmo[4], "hour": sc.hour if sc.hour >= 0.0 else null, "thermals": sc.thermals if not sc.thermals.is_empty() else null})
	var st: Array = sc.start
	var s := FlightModel.create_state(sc.aircraft, st[0], st[1], st[2], st[3], sc.on_ground)
	var tow: Tow.State = null
	var winch: Winch.State = null
	if sc.mode == "tow":
		tow = Tow.create(height)
	elif sc.mode == "winch":
		winch = Winch.create(height, st[0], st[2])
	elif not sc.on_ground:
		FlightModel.launch(s, sc.launch)

	var out := [_row(s)]
	var input := FlightModel.Input3.new()
	var seg_i := 0
	var segs: Array = sc.segs
	var dt: float = sc.dt
	# Godot の文字列→数値変換は最後の 1 桁がずれることがあるので、1/120 s のような刻みはそのまま作り直す
	if absf(1.0 / dt - roundf(1.0 / dt)) < 1e-6:
		dt = 1.0 / roundf(1.0 / dt)
	for i in int(sc.steps):
		if seg_i < segs.size() and segs[seg_i].step == i:
			var v: Array = segs[seg_i].v
			if not is_nan(v[0]): input.roll = v[0]
			if not is_nan(v[1]): input.pitch = v[1]
			if not is_nan(v[2]): input.yaw = v[2]
			if not is_nan(v[3]): s.brake = v[3]
			if not is_nan(v[9]): s.ballast = v[9]
			if not is_nan(v[4]): FlightModel.clamp_trim(s, v[4])
			if not is_nan(v[5]): s.engine_on = v[5] != 0.0
			if not is_nan(v[6]): s.throttle = v[6]
			if not is_nan(v[7]): s.gear_up = v[7] != 0.0
			if not is_nan(v[8]): s.wheel_brake = v[8]
			seg_i += 1
		var t_now := i * dt
		if tow != null and tow.attached and sc.release >= 0.0 and t_now >= sc.release - 1e-9:
			Tow.release(tow, s, height)
		if winch != null and winch.attached and sc.release >= 0.0 and t_now >= sc.release - 1e-9:
			Winch.release(winch, s, "pilot")
		if tow != null and tow.attached:
			Tow.step(tow, s, dt, height)
		elif winch != null and winch.attached:
			var ext := Winch.step(winch, s, dt)
			var p := (Winch.assist_pitch(winch, s) if sc.assist else input.pitch) + Winch.pitch_bias(winch, s)
			FlightModel.step(s, FlightModel.Input3.new(input.roll, p, input.yaw), dt, atmo, height, sc.assist, ext)
		else:
			FlightModel.step(s, input, dt, atmo, height, sc.assist)
		if (i + 1) % int(sc.sampleEvery) == 0:
			out.append(_row(s))

	var e_pos := 0.0
	var e_vel := 0.0
	var e_ang := 0.0
	var ground_mismatch := 0
	for r in mini(out.size(), ref.size()):
		var c: PackedFloat64Array = out[r]
		var j: PackedFloat64Array = ref[r]
		for k in [1, 2, 3]:
			e_pos = maxf(e_pos, absf(c[k] - j[k]))
		for k in [4, 5, 6]:
			e_vel = maxf(e_vel, absf(c[k] - j[k]))
		for k in [7, 8, 9, 10]:
			e_ang = maxf(e_ang, absf(_angle_diff(c[k], j[k])))
		if c[13] != j[13]:
			ground_mismatch += 1
	var ok := out.size() == ref.size() and e_pos <= TOL_POS and e_vel <= TOL_VEL and e_ang <= TOL_ANG and ground_mismatch == 0
	print("%s %-20s 行 %d  位置差 %s m  速度差 %s m/s  角度差 %s rad  接地不一致 %d" % [
		"OK" if ok else "NG", name, out.size(), _sci(e_pos), _sci(e_vel), _sci(e_ang), ground_mismatch])
	return ok


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var dir: String = args[0] if args.size() > 0 else "tests/build/reference"
	if dir.is_relative_path():
		dir = ProjectSettings.globalize_path("res://").path_join(dir)
	var failed := 0
	for n in NAMES:
		if not _run(dir, n):
			failed += 1
	print("\n%d 件が不一致" % failed if failed else "\nすべて一致")
	quit(1 if failed else 0)
