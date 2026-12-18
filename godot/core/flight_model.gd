# 質点＋姿勢の簡易 6 自由度風モデル。src/sim/flight.js の 1 対 1 移植（計算の順番も同じ）。
# 力：揚力（迎角から CL）、抗力（極曲線＋エアブレーキ）、推力、重力、車輪の転がり抵抗。
# スティック前後 = 迎角の指示（手を離すとトリム速度に戻る、実機と同じ速度安定）。
# 外力（ウインチ索の張力など）は ext [N] で受け取る。
class_name FlightModel
extends RefCounted

const RHO := Atmo.RHO
const G := Atmo.G

const RUNWAY_HEADING := -0.131                 # RWY 36 の方位（北から時計回り, rad）
const TAKEOFF_HEADING := RUNWAY_HEADING + PI   # 普段は RWY 18（北端から南へ）
const RUNWAY_LENGTH := 1500.0
const RUNWAY_WIDTH := 90.0


# 機体の値（flight.js の AIRCRAFT と同じ。公表値に合わせてある）
class Aircraft:
	var id := ""
	var name := ""
	var mass := 0.0
	var S := 0.0
	var span := 0.0
	var CLa := 0.0
	var alpha0 := 0.0
	var CLmax := 0.0
	var CD0 := 0.0
	var k := 0.0
	var CLhi := 0.0
	var kHi := 0.0
	var CLlo := 0.0
	var kLo := 0.0
	var CDbrake := 0.0
	var trim := 0.0
	var vne := 0.0
	var gearH := 0.0
	var groundAlpha := 0.0
	var mu := 0.0
	var brakeMu := 0.0
	var rollRate := 0.0
	var rollTau := 0.0
	var power := 0.0
	var propEff := 0.0
	var staticThrust := 0.0
	var aerobatic := false   # 横転・宙返りができる（曲技機）
	var flapCL := 0.0        # フラップ全開での揚力の増分（あれば B／A がフラップ、車輪ブレーキは wheel_brake）
	var CDgear := 0.0        # 脚を出しているときの抗力（引き込み脚の機体）
	var critAlt := 0.0       # 過給機の全開高度 [m]（0 なら自然吸気）
	var torqueYaw := 0.0     # 離陸滑走でプロペラの反トルクに取られる偏揺れ [rad/s]（全推力で）
	var jet := false         # ターボファン（推力は高度で減り、速度ではあまり変わらない）
	# 以下は flight.js の AIRCRAFT の説明を参照（どれも推定）
	var spinRate := 0.0      # 自転（スピン）の旋転の速さの目安 [rad/s]。0 なら自転しない
	var brakeLift := 0.0     # エアブレーキ全開で失う揚力の割合
	var monoWheel := false   # 主輪が 1 個（地上では補助翼で翼を水平に保つ）
	var tipAngle := 0.0      # 翼端が地面に着く傾き [rad]
	var loopGain := 0.0      # 横滑りしたときの偏揺れ（正＝グラウンドループしやすい尾輪式・グライダー、負＝前輪式）
	var ballastMax := 0.0    # 水バラストの最大量 [kg]


static func aircraft(type: String) -> Aircraft:
	var a := Aircraft.new()
	a.id = type
	var v: Dictionary
	if type == "dimona":
		v = {"name": "SUPER DIMONA TC100", "mass": 770, "S": 15.3, "span": 16.3, "CLa": 5.3, "alpha0": -0.04, "CLmax": 1.75,
			"CD0": 0.016, "k": 0.0215, "CLhi": 1.1, "kHi": 0.03, "CLlo": 0.35, "kLo": 0.02, "CDbrake": 0.07, "trim": 28, "vne": 72, "gearH": 1.25, "groundAlpha": 0.02,
			"mu": 0.06, "brakeMu": 0.35, "rollRate": 0.6, "rollTau": 0.4, "power": 73500, "propEff": 0.58, "staticThrust": 2100,
			"spinRate": 1.35, "brakeLift": 0.1, "loopGain": -0.05}
	elif type == "extra":
		# Extra 330LX（曲技機、315 hp）。src/sim/flight.js の AIRCRAFT.extra と同じ値
		v = {"name": "Extra 330LX（曲技機）", "mass": 870, "S": 10.7, "span": 7.5, "CLa": 4.6, "alpha0": 0.0, "CLmax": 1.25,
			"CD0": 0.031, "k": 0.081, "CLhi": 0.9, "kHi": 0.02, "CLlo": -1.0, "kLo": 0.0, "CDbrake": 0.0, "trim": 50, "vne": 113, "gearH": 1.12, "groundAlpha": 0.10,
			"mu": 0.05, "brakeMu": 0.4, "rollRate": 3.5, "rollTau": 0.12, "power": 235000, "propEff": 0.8, "staticThrust": 6500, "aerobatic": true,
			"spinRate": 2.2, "loopGain": 0.035}
	elif type == "shinden":
		# 九州飛行機 J7W1 震電（試作局地戦闘機）。src/sim/flight.js の AIRCRAFT.shinden と同じ値（根拠もそちら）
		v = {"name": "震電 J7W1（試作戦闘機）", "mass": 4928, "S": 20.5, "span": 11.114, "CLa": 4.8, "alpha0": -0.02, "CLmax": 1.35,
			"CD0": 0.020, "k": 0.066, "CLhi": 1.0, "kHi": 0.02, "CLlo": -1.0, "kLo": 0.0, "CDbrake": 0.03, "flapCL": 0.6, "CDgear": 0.012, "trim": 85, "vne": 200, "gearH": 2.0, "groundAlpha": 0.03,
			"mu": 0.04, "brakeMu": 0.35, "rollRate": 1.4, "rollTau": 0.25, "power": 1300000, "propEff": 0.82, "staticThrust": 17000, "critAlt": 8400, "torqueYaw": 0.05, "aerobatic": true,
			"spinRate": 1.6, "loopGain": -0.06}
	elif type == "hondajet":
		# HondaJet HA-420（ビジネスジェット）。src/sim/flight.js の AIRCRAFT.hondajet と同じ値
		v = {"name": "HondaJet HA-420（ビジネスジェット）", "mass": 4400, "S": 17.3, "span": 12.12, "CLa": 5.2, "alpha0": -0.03, "CLmax": 1.5,
			"CD0": 0.024, "k": 0.047, "CLhi": 1.1, "kHi": 0.02, "CLlo": -1.0, "kLo": 0.0, "CDbrake": 0.05, "flapCL": 0.85, "CDgear": 0.015, "trim": 85, "vne": 139, "gearH": 1.25, "groundAlpha": 0.02,
			"mu": 0.025, "brakeMu": 0.4, "rollRate": 0.8, "rollTau": 0.45, "power": 1, "propEff": 0, "staticThrust": 18200, "jet": true,
			"spinRate": 0.0, "loopGain": -0.08}
	else:
		v = {"name": "Duo Discus T（複座）", "mass": 620, "S": 16.4, "span": 20, "CLa": 5.6, "alpha0": -0.045, "CLmax": 1.5,
			"CD0": 0.00874, "k": 0.01414, "CLhi": 1.0, "kHi": 0.04, "CLlo": 0.4, "kLo": 0.025, "CDbrake": 0.08, "trim": 25, "vne": 69.4, "gearH": 0.95, "groundAlpha": 0.06,
			"mu": 0.07, "brakeMu": 0.35, "rollRate": 0.45, "rollTau": 0.5, "power": 0, "propEff": 0, "staticThrust": 0,
			"spinRate": 1.25, "brakeLift": 0.1, "monoWheel": true, "tipAngle": 0.1, "loopGain": 0.035, "ballastMax": 80}
	for key in v:
		a.set(key, v[key])
	return a


class State:
	var type := ""
	var a: Aircraft
	var x := 0.0
	var y := 0.0
	var z := 0.0
	var vx := 0.0
	var vy := 0.0
	var vz := 0.0
	var heading := 0.0
	var bank := 0.0
	var pitch := 0.0
	var alpha := 0.0
	var beta := 0.0
	var p := 0.0
	var spin := 0.0           # 自転（スピン）の旋転の速さ [rad/s]（右回りが正）
	var ballast := 0.0        # 水バラスト [kg]
	var bounces := 0          # 着陸で跳ねた回数
	var airspeed := 0.0
	var ias := 0.0
	var on_ground := false
	var has_flown := false
	var trim := 0.0
	var brake := 0.0
	var stall := 0.0
	var te := 0.0
	var te_raw := 0.0
	var lift := 0.0
	var g := 1.0
	var engine_on := false
	var throttle := 0.0
	var rpm := 0.0
	var gear_up := false      # 脚を引き込んでいる
	var wheel_brake := 0.0    # 車輪ブレーキ 0〜1（フラップのある機体）
	var time := 0.0
	var touchdown = null   # Dictionary（接地の記録：vs, bank, speed, ground_speed, drift, on_runway, along, cross, gear_up, bounces, heading, swing, wing_drag）または null
	var prev_v := 0.0
	var distance := 0.0
	var max_agl := 0.0
	var aileron := 0.0
	var elevator := 0.0
	var rudder := 0.0
	var wheel_spin := 0.0


class Input3:
	var roll := 0.0
	var pitch := 0.0
	var yaw := 0.0

	func _init(r := 0.0, p := 0.0, y := 0.0) -> void:
		roll = r
		pitch = p
		yaw = y


static var _wind := Atmo.Wind.new()


static func wrap_pi(x: float) -> float:
	return x - TAU * floorf((x + PI) / TAU)


static func smooth(t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


# いまの全備重量 [kg]（水バラスト込み）
static func total_mass(s: State) -> float:
	return s.a.mass + s.ballast


static func profile_cd(a: Aircraft, CL: float) -> float:
	var hi := maxf(0.0, CL - a.CLhi)
	var lo := maxf(0.0, a.CLlo - CL)
	return a.CD0 + a.kHi * hi * hi + a.kLo * lo * lo


# 滑走路座標：along（RWY 36 の向きに正）、cross（右に正）
static func runway_coords(x: float, z: float) -> Vector2:
	var s := sin(RUNWAY_HEADING)
	var c := cos(RUNWAY_HEADING)
	return Vector2(x * s - z * c, x * c + z * s)


static func in_runway(x: float, z: float) -> bool:
	var rc := runway_coords(x, z)
	return absf(rc.x) < RUNWAY_LENGTH / 2.0 and absf(rc.y) < RUNWAY_WIDTH / 2.0


static func create_state(type: String, x: float, y: float, z: float, heading: float, on_ground: bool) -> State:
	var s := State.new()
	s.type = type
	s.a = aircraft(type)
	s.x = x
	s.y = y
	s.z = z
	s.heading = heading
	s.on_ground = on_ground
	s.has_flown = not on_ground
	s.trim = s.a.trim
	s.throttle = 1.0 if on_ground else 0.65
	return s


# 空中スタート：対気速度 speed で機首方向へ
static func launch(s: State, speed: float) -> void:
	s.vx = sin(s.heading) * speed
	s.vz = -cos(s.heading) * speed
	s.vy = 0.0
	s.airspeed = speed
	s.ias = speed * sqrt(Atmo.air_density(s.y) / RHO)
	s.prev_v = speed
	s.alpha = trim_alpha(s.a, s.trim, total_mass(s))


static func trim_alpha(a: Aircraft, v: float, mass := -1.0) -> float:
	var CL := 2.0 * (mass if mass > 0.0 else a.mass) * G / (RHO * a.S * v * v)
	return CL / a.CLa + a.alpha0


# 迎角 → [CL, stall]。flap：フラップの下げ具合 0〜1（揚力曲線が flapCL だけ上へずれる）。
# spoil：エアブレーキで失う揚力の割合。Vector2 は 32 bit なので、精度の要る計算は cl_of64 を使う
static func cl_of(a: Aircraft, alpha: float, flap := 0.0, spoil := 0.0) -> Vector2:
	var r := cl_of64(a, alpha, flap, spoil)
	return Vector2(r[0], r[1])


static func cl_of64(a: Aircraft, alpha: float, flap := 0.0, spoil := 0.0) -> PackedFloat64Array:
	var dCL := a.flapCL * flap
	var CLmax := a.CLmax + dCL
	var alpha0 := a.alpha0 - dCL / a.CLa
	var stall_a := CLmax / a.CLa + alpha0
	var keep := 1.0 - spoil
	if alpha <= stall_a:
		return PackedFloat64Array([a.CLa * (alpha - alpha0) * keep, 0.0])
	var over := alpha - stall_a
	return PackedFloat64Array([maxf(0.75, CLmax - over * 4.0) * keep, minf(1.0, over / 0.06)])


static func _hypot3(x: float, y: float, z: float) -> float:
	return sqrt(x * x + y * y + z * z)


# 1 ステップ進める。input の各軸は -1..1。height は Callable(x, z) -> 地面の標高 [m]。ext は外力 [N]。
static func step(s: State, input: Input3, dt: float, atmo: Atmo, height: Callable, assist: bool, ext := Vector3.ZERO) -> State:
	var a := s.a
	var wind := _wind
	var mass := a.mass + s.ballast
	var W := mass * G
	var rho := Atmo.air_density(s.y)
	var sigma := sqrt(rho / RHO)
	var ground: float = height.call(s.x, s.z)
	var agl := s.y - ground - a.gearH
	atmo.wind(s.x, s.z, maxf(0.0, agl), s.time, wind)
	s.lift = wind.lift

	# エンジン回転数（一次遅れ）と推力
	var T := 0.0
	if a.power > 0.0:
		var target := 1800.0 + 3700.0 * s.throttle if s.engine_on else 0.0
		s.rpm += (target - s.rpm) * minf(1.0, dt * ((0.6 if a.jet else 1.6) if s.engine_on else 0.7))   # ジェットは回転の上がりが遅い
		var pw := maxf(0.0, (s.rpm - 1400.0) / 4100.0)
		var Vf := maxf(s.airspeed, 1.0)
		if not s.engine_on:
			T = 0.0
		elif a.jet:
			T = a.staticThrust * pw * pow(rho / RHO, 0.9) * maxf(0.3, 1.0 - 0.0015 * s.airspeed)   # ターボファン
		else:
			# 自然吸気なら出力は空気密度に比例。過給機付き（critAlt）は全開高度までは落ちない
			var dens := minf(1.0, rho / Atmo.air_density(a.critAlt)) if a.critAlt > 0.0 else rho / RHO
			T = minf(a.staticThrust * pw, a.power * pow(pw, 1.5) * a.propEff / Vf) * dens
	var flap := s.brake if a.flapCL > 0.0 else 0.0
	var spoil := s.brake * a.brakeLift

	# 対気速度
	var ax := s.vx - wind.x
	var ay := s.vy - wind.y
	var az := s.vz - wind.z
	var V := _hypot3(ax, ay, az)

	# 操縦舵面（描画用）
	s.aileron += (input.roll - s.aileron) * minf(1.0, dt * 8.0)
	s.elevator += (input.pitch - s.elevator) * minf(1.0, dt * 8.0)
	s.rudder += (input.yaw - s.rudder) * minf(1.0, dt * 8.0)

	var brake_cd := s.brake * a.CDbrake

	if s.on_ground:
		# ---- 地上滑走 ----（flight.js と同じ。速度を機軸の前後 gs と左右 slide に分ける）
		var hx := sin(s.heading)
		var hz := -cos(s.heading)
		var rx := -hz
		var rz := hx
		var gs := s.vx * hx + s.vz * hz
		var slide := s.vx * rx + s.vz * rz
		var wr := wind.x * rx + wind.z * rz                 # 横風（右へ吹く成分。正なら左からの風）
		var Va := maxf(0.0, gs - (wind.x * hx + wind.z * hz))
		var authority := minf(1.0, maxf(0.0, (Va * sigma - 12.0) / 10.0))
		s.beta += (0.0 - s.beta) * minf(1.0, dt * 4.0)
		s.spin += (0.0 - s.spin) * minf(1.0, dt * 4.0)
		var alpha_cmd := a.groundAlpha + maxf(0.0, input.pitch) * 0.17 * authority
		s.alpha += (alpha_cmd - s.alpha) * minf(1.0, dt * 3.0)
		var CL: float = cl_of64(a, s.alpha, flap, spoil)[0]
		var q := 0.5 * rho * Va * Va
		var L := q * a.S * CL
		var D := q * a.S * (profile_cd(a, CL) + a.k * CL * CL + brake_cd)
		var N := maxf(0.0, W - L - ext.y)
		var load := N / W
		var mu := a.mu + (s.wheel_brake if a.flapCL > 0.0 else s.brake) * a.brakeMu
		# 車輪の横の摩擦で横滑りが止まる。滑っている間は前へ進む勢いも削られる
		var d_slide := 0.6 * G * load * dt
		var slide0 := absf(slide)
		slide = 0.0 if slide0 <= d_slide else slide - signf(slide) * d_slide
		var scrub := 0.3 * G * load * minf(1.0, slide0 / maxf(gs, 2.0)) if slide0 > d_slide else 0.0
		# 主輪 1 個の機体：翼端が地面を擦っていると抵抗になり、擦った側へ機首が取られる
		var tip := a.tipAngle if a.monoWheel else 0.0
		var drag := signf(s.bank) if tip > 0.0 and absf(s.bank) >= tip - 1e-6 and gs > 2.0 else 0.0
		var fr := mu * N + (scrub + absf(drag) * 1.2) * mass if gs > 0.05 else 0.0
		var acc := (T + ext.x * hx + ext.z * hz - D - fr) / mass
		gs = maxf(0.0, gs + acc * dt)
		# 方向：ラダー（アシスト時は左右キーでも曲がる）、風見、横滑りによる偏揺れ、翼端の引きずり
		var roll := minf(1.0, gs / 4.0 + 0.15)
		var yaw_rate := (input.roll * 0.9 + input.yaw if assist else input.yaw) * 0.32 * roll
		yaw_rate += 0.012 * (slide - wr) * minf(1.0, gs / 5.0) * (0.3 if assist else 1.0)
		yaw_rate -= a.loopGain * slide * minf(1.0, gs / 10.0)
		yaw_rate += drag * 0.2 * minf(1.0, gs / 8.0)
		if a.torqueYaw != 0.0:
			yaw_rate += a.torqueYaw * T / a.staticThrust   # 強いプロペラの反トルクで機首が取られる
		s.vx = hx * gs + rx * slide
		s.vz = hz * gs + rz * slide
		s.vy = 0.0
		s.heading += yaw_rate * dt
		# 翼の傾き
		if tip > 0.0 and not (not s.has_flown and Va * sigma < 10.0):
			var qr := Va * sigma / 14.0
			var qf := minf(1.0, qr * qr)
			var lean := 1.0 if s.bank > 1e-4 else (-1.0 if s.bank < -1e-4 else (1.0 if wr >= 0.0 else -1.0))
			var ail := clampf(-s.bank * 12.0 - wr * 0.04, -1.0, 1.0) if assist else input.roll
			s.p = ail * 0.5 * qf + 0.006 * wr * minf(1.0, (absf(wr) + Va) / 10.0) + 0.15 * lean * (1.0 - qf)
			s.bank = clampf(s.bank + s.p * dt, -tip, tip)
		else:
			s.p = 0.0
			s.bank += (0.0 - s.bank) * minf(1.0, dt * 4.0)
		s.x += s.vx * dt
		s.z += s.vz * dt
		s.y = float(height.call(s.x, s.z)) + a.gearH
		s.pitch = s.alpha - a.groundAlpha * 0.5
		s.airspeed = Va
		s.ias = Va * sigma
		s.stall = 0.0
		s.g = 1.0
		s.wheel_spin += gs * dt / 0.3
		# 着陸滑走の記録
		if s.touchdown != null and gs > 8.0:
			var td: Dictionary = s.touchdown
			td.swing = maxf(td.swing, absf(wrap_pi(s.heading - td.heading)))
			if drag != 0.0:
				td.wing_drag = true
		# 離陸：揚力が重量を上回ったら浮揚
		if L + ext.y > W * 1.02 and Va * sigma > 15.0:
			s.on_ground = false
			s.vy = 0.3
			s.y += 0.05
			s.has_flown = true
			s.touchdown = null
			s.bounces = 0
	else:
		# ---- 空中 ----
		if V < 3.0:
			V = 3.0
		var vx := ax / V
		var vy := ay / V
		var vz := az / V
		var a_trim := trim_alpha(a, s.trim, mass)
		# 自転中は迎角が大きいまま保たれる（操縦桿を中立に戻しただけでは抜けにくい）
		var alpha_cmd := a_trim + (input.pitch * 0.17 if input.pitch >= 0.0 else input.pitch * 0.2) + 0.06 * absf(s.spin)
		var ias := V * sigma
		var eff := minf(1.0, ias / 18.0)
		s.alpha += (alpha_cmd - s.alpha) * minf(1.0, dt * 3.2 * eff)
		var cs := cl_of64(a, s.alpha, flap, spoil)
		var CL := cs[0]
		var stall := cs[1]
		s.stall = stall
		var q := 0.5 * rho * V * V
		var L := q * a.S * CL
		# 横・方向
		var effV := minf(1.0, ias / 20.0)
		var beta_cmd := input.yaw * 0.12 * effV
		if not assist:
			beta_cmd -= 0.09 * s.aileron * minf(1.2, CL)
		s.beta += (beta_cmd - s.beta) * minf(1.0, dt * 2.5 * maxf(0.3, effV))
		# 自転（スピン）。説明は flight.js
		var deep := smooth((stall - 0.25) / 0.5) if a.spinRate > 0.0 else 0.0
		var asym := input.yaw * 0.9 + s.beta * 5.0 - s.aileron * 0.5 + 0.3 * sin(s.bank) + 0.12 * sin(s.time * 0.7 + 1.3)
		if assist:
			asym *= 0.35
		var keep := 0.0 if assist else 0.7 * signf(s.spin) * smooth((absf(s.spin) - 0.3) / 0.4)
		var spin_cmd := deep * clampf(asym + keep, -1.0, 1.0) * a.spinRate
		s.spin += (spin_cmd - s.spin) * minf(1.0, dt / (0.8 if deep > 0.0 else 0.45))
		var sn := s.spin / a.spinRate if a.spinRate > 0.0 else 0.0
		var sa := absf(sn)
		# 地面効果（McCormick の近似）
		var hb := maxf(0.05, (agl + a.gearH) / a.span)
		var ge := (16.0 * hb * hb) / (1.0 + 16.0 * hb * hb)
		var CD := profile_cd(a, CL) + a.k * ge * CL * CL + brake_cd + (a.CDgear if a.CDgear > 0.0 and not s.gear_up else 0.0) \
			+ stall * 0.09 + absf(s.beta) * 0.03 + s.beta * s.beta * 0.5 + sa * sa * 0.9
		var D := q * a.S * CD
		# 左右の翼にかかる上昇気流の差
		var hs := a.span * 0.5
		var rgx := cos(s.heading)
		var rgz := sin(s.heading)
		var wl := atmo.lift(s.x - rgx * hs, s.z - rgz * hs, maxf(0.0, agl), s.time)
		var wr := atmo.lift(s.x + rgx * hs, s.z + rgz * hs, maxf(0.0, agl), s.time)
		var disturb := (wl - wr) / a.span + wind.roll
		var spin_roll := 1.6 * (sn * 1.15 - s.bank) * sa
		if assist and not a.aerobatic:
			var target := input.roll * 0.95
			var b0 := s.bank
			s.bank += (target - s.bank) * minf(1.0, dt * 1.6 * effV) + (disturb * 0.3 + spin_roll) * dt
			s.p = (s.bank - b0) / dt
		else:
			var p_cmd := input.roll * a.rollRate * effV * (1.0 - stall * 0.5) \
				+ 0.8 * s.beta * effV + 0.02 * sin(2.0 * s.bank) * a.span / maxf(V, 10.0) + disturb + spin_roll
			s.p += (p_cmd - s.p) * minf(1.0, dt / a.rollTau)
			s.bank += s.p * dt
		# 曲技機は横転できる（傾きは ±π で一周）。ほかは ±77° で止める
		var aerobatic: bool = a.aerobatic
		if aerobatic:
			s.bank = wrap_pi(s.bank)
		else:
			s.bank = maxf(-1.35, minf(1.35, s.bank))
		var hv0 := atan2(ax, -az)

		# 右方向ベクトル r = v × up、揚力方向 = (r × v)·cos(bank) + r·sin(bank)
		var rx := -vz
		var rz := vx
		var rl := sqrt(rx * rx + rz * rz)
		if rl == 0.0:
			rl = 1.0
		rx /= rl
		rz /= rl
		var ux := -rz * vy
		var uy := rz * vx - rx * vz
		var uz := rx * vy
		var cb := cos(s.bank)
		var sb := sin(s.bank)
		var lx := ux * cb + rx * sb
		var ly := uy * cb
		var lz := uz * cb + rz * sb
		var side := q * a.S * 0.25 * s.beta

		var fx := L * lx - D * vx + T * vx + side * rx + ext.x
		var fy := L * ly - D * vy + T * vy + ext.y
		var fz := L * lz - D * vz + T * vz + side * rz + ext.z
		s.g = L / W

		s.vx += fx / mass * dt
		s.vy += (fy / mass - G) * dt
		s.vz += fz / mass * dt
		# 自転：機体ごと鉛直軸まわりに回る
		if s.spin != 0.0:
			var cs2 := cos(s.spin * dt)
			var sn2 := sin(s.spin * dt)
			var e := s.vx - wind.x
			var n := -(s.vz - wind.z)
			s.vx = wind.x + e * cs2 + n * sn2
			s.vz = wind.z - (n * cs2 - e * sn2)
		s.x += s.vx * dt
		s.y += s.vy * dt
		s.z += s.vz * dt

		ax = s.vx - wind.x
		ay = s.vy - wind.y
		az = s.vz - wind.z
		V = _hypot3(ax, ay, az)
		s.airspeed = V
		s.ias = V * sigma
		var hv1 := atan2(ax, -az)
		s.heading = hv1 + s.beta
		var gamma := asin(maxf(-1.0, minf(1.0, ay / maxf(V, 0.1))))
		if aerobatic:
			# 宙返りの頂点（真上・真下を越える）で飛行方向の水平成分が反転したら、傾きの基準も裏返る（bank + π）
			if absf(wrap_pi(hv1 - hv0)) > PI / 2.0 and absf(gamma) > 1.0:
				s.bank = wrap_pi(s.bank + PI)
			s.pitch = gamma + (s.alpha - 0.03) * cos(s.bank)   # 背面では迎角の分だけ機首が下がる
		else:
			s.pitch = gamma + s.alpha - 0.03
		s.max_agl = maxf(s.max_agl, agl)

		# 接地判定
		var g2: float = float(height.call(s.x, s.z)) + a.gearH
		if s.y <= g2:
			var rc := runway_coords(s.x, s.z)
			var sink := -s.vy
			var hx := sin(s.heading)
			var hz := -cos(s.heading)
			var gs2 := maxf(0.0, s.vx * hx + s.vz * hz)
			var slide := 0.0 if assist else s.vx * -hz + s.vz * hx   # アシスト時は偏流を残さない
			# 記録するのは最初の接地の場所と、いちばん強かった接地の沈下率・傾き・偏流
			if s.touchdown == null:
				s.touchdown = {
					"vs": 0.0, "bank": 0.0, "speed": 0.0, "ground_speed": 0.0, "drift": 0.0,
					"on_runway": absf(rc.x) < RUNWAY_LENGTH / 2.0 and absf(rc.y) < RUNWAY_WIDTH / 2.0, "along": rc.x, "cross": rc.y, "gear_up": s.gear_up,
					"bounces": 0, "heading": s.heading, "swing": 0.0, "wing_drag": false,
				}
			var td: Dictionary = s.touchdown
			if td.speed == 0.0 or sink > -td.vs:
				td.vs = s.vy
				td.bank = s.bank
				td.speed = s.airspeed
				td.ground_speed = sqrt(s.vx * s.vx + s.vz * s.vz)
				td.drift = atan2(slide, maxf(gs2, 1.0))
			s.y = g2
			if sink > 1.2 and sink <= 3.5 and s.bounces < 3 and not s.gear_up:
				# 強い接地：脚とタイヤが押し返して跳ね上がる（バウンド）
				s.bounces += 1
				td.bounces = s.bounces
				s.vy = sink * 0.45
				s.vx *= 0.97
				s.vz *= 0.97
			else:
				s.on_ground = true
				s.vx = hx * gs2 - hz * slide
				s.vz = hz * gs2 + hx * slide
				s.vy = 0.0
				s.alpha = a.groundAlpha
				s.spin = 0.0
				td.heading = s.heading

	# 総エネルギー（TE）補正付き昇降計：vy + V·dV/dt / g、計器の遅れ 0.6 s
	var dV := (s.airspeed - s.prev_v) / dt
	s.prev_v = s.airspeed
	s.te_raw = 0.0 if s.on_ground else s.vy + s.airspeed * dV / G
	s.te += (maxf(-12.0, minf(12.0, s.te_raw)) - s.te) * minf(1.0, dt / 0.6)
	s.distance += sqrt(s.vx * s.vx + s.vz * s.vz) * dt
	s.time += dt
	return s


static func stall_speed(a: Aircraft, mass := -1.0) -> float:
	return sqrt(2.0 * (mass if mass > 0.0 else a.mass) * G / (RHO * a.S * a.CLmax))


static func clamp_trim(s: State, v: float) -> float:
	s.trim = maxf(stall_speed(s.a, total_mass(s)) * 1.15, minf(s.a.vne * 0.8, v))
	return s.trim
