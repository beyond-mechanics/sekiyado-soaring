# 曲技の判定（scripts/figure_judge.gd）の試験：Extra で横転と宙返りを操縦して、判定の言葉が出るか確かめる。
# godot --headless --path godot -s tests/figure_judge_test.gd
extends SceneTree


static func flat(_x: float, _z: float) -> float:
	return 0.0


func _init() -> void:
	var atmo := Atmo.new({"wind_speed": 0.0, "wind_from": 0.0, "thermal_scale": 0.0, "turbulence": 0.0, "cloud_base": 1500.0})
	var s := FlightModel.create_state("extra", 0.0, 900.0, 0.0, 0.0, false)
	FlightModel.launch(s, 90.0)
	s.engine_on = true
	s.throttle = 1.0
	var judge := FigureJudge.new()
	var dt := 1.0 / 120.0
	var got := []
	# [開始秒, 補助翼, 昇降舵]
	var plan := [[0.0, 0.0, 0.0], [2.0, 1.0, 0.0], [3.85, 0.0, 0.0], [8.0, 0.0, 1.0], [30.0, 0.0, 0.0]]
	var t := 0.0
	var inp := FlightModel.Input3.new(0, 0, 0)
	while t < 45.0:
		for p in plan:
			if t >= p[0]:
				inp = FlightModel.Input3.new(p[1], p[2], 0.0)
		# 宙返りの後半：水平に戻ったら舵を戻す
		if t > 12.0 and inp.pitch > 0.0 and absf(s.vy) < 3.0 and absf(s.bank) < 0.5:
			plan[4][0] = t
		FlightModel.step(s, inp, dt, atmo, Callable(self, "flat"), false)
		var m := judge.step(s, dt)
		if m != "":
			print("%.1f s: %s" % [t, m])
			got.append(m)
		t += dt
	var ok: bool = got.size() >= 2 and str(got[0]).contains("横転") and str(got[1]).contains("宙返り")
	print("OK" if ok else "NG", " 判定 ", got.size(), " 件")
	quit(0 if ok else 1)
