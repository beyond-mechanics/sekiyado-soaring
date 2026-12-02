# 大気モデル：平均風（高度による変化）、乱気流、上昇気流（周囲の下降気流と風下への傾き付き）。
# src/sim/atmosphere.js の 1 対 1 移植。計算の順番も JS 版と同じにしてある（godot/tests で軌跡が一致するか確かめる）。
# 座標系：x=東, y=上, z=南（北は -z）。Godot の座標系とそのまま同じ。
class_name Atmo
extends RefCounted

const RHO := 1.225
const G := 9.81

# 練習用に位置を固定した上昇気流（地図とガイドに表示）
const FIXED_THERMALS := [
	{"x": -900.0, "z": -900.0, "r": 260.0, "w": 3.0},
	{"x": 1250.0, "z": 500.0, "r": 300.0, "w": 3.5},
	{"x": 500.0, "z": -2000.0, "r": 230.0, "w": 2.6},
	{"x": -2600.0, "z": 1800.0, "r": 280.0, "w": 2.8},
	{"x": 2900.0, "z": -2700.0, "r": 320.0, "w": 3.2},
	{"x": -1800.0, "z": -3600.0, "r": 250.0, "w": 2.4},
]


class Thermal:
	var x := 0.0
	var z := 0.0
	var r := 0.0
	var w := 0.0
	var period := 0.0
	var t0 := 0.0
	var phase := 0.0


class Phase:
	var env := 0.0
	var ox := 0.0
	var oz := 0.0
	var top := 0.0
	var age := 0.0


class Wind:
	var x := 0.0
	var y := 0.0
	var z := 0.0
	var lift := 0.0
	var roll := 0.0


# 国際標準大気（ISA）の空気密度 [kg/m³]
static func air_density(h: float) -> float:
	return RHO * pow(maxf(0.2, 1.0 - 2.25577e-5 * h), 4.2559)


static func hash1(n: float) -> float:
	var s := sin(n * 127.1) * 43758.5453
	return s - floorf(s)


# 滑らかな 1 次元ノイズ（乱気流用）
static func noise1(t: float, seed: float) -> float:
	var i := floorf(t)
	var f := t - i
	var u := f * f * (3.0 - 2.0 * f)
	return (hash1(i + seed * 17.3) * (1.0 - u) + hash1(i + 1.0 + seed * 17.3) * u) * 2.0 - 1.0


static func smooth(t: float) -> float:
	t = maxf(0.0, minf(1.0, t))
	return t * t * (3.0 - 2.0 * t)


# 日射による上昇気流の強さ（0〜1）
static func diurnal_factor(hour: float) -> float:
	return smooth((hour - 8.5) / 3.0) * smooth((18.0 - hour) / 3.0)


# 時刻ごとの雲底（対地）[m]
static func cloud_base_for_hour(hour: float) -> float:
	return 700.0 + 800.0 * smooth((hour - 9.0) / 5.0)


# 寿命のある上昇気流の今の状態（atmosphere.js の thermalPhase）
static func thermal_phase(t: Thermal, time: float, cloud_base: float, out: Phase) -> Phase:
	if not (t.period > 0.0):
		out.env = 0.85 + 0.15 * sin(time * 0.01 + t.phase)
		out.ox = 0.0
		out.oz = 0.0
		out.top = INF
		out.age = 0.4
		return out
	var u := (time + t.t0) / t.period
	var k := floorf(u)
	var cyc := u - k
	out.age = cyc
	out.env = pow(sin(PI * cyc / 0.8), 0.7) * (0.7 + 0.6 * hash1(k * 3.7 + t.z * 0.01)) if cyc < 0.8 else 0.0
	out.ox = (hash1(k * 7.13 + t.x * 0.01) - 0.5) * t.r * 1.2
	out.oz = (hash1(k * 5.31 + t.z * 0.013) - 0.5) * t.r * 1.2
	out.top = cloud_base * minf(1.0, cyc / 0.22)
	return out


var wind_speed := 0.0
var wind_from := 0.0          # 風が吹いてくる方位 [rad]
var thermal_scale := 1.0
var turbulence := 0.5
var hour := -1.0              # 負なら時刻なし（日射の変化なし）
var diurnal := 1.0
var cloud_base := 1350.0
var wdx := 0.0                # 吹いていく方向の単位ベクトル
var wdz := 0.0
var thermals: Array[Thermal] = []
var _ph := Phase.new()


# settings：wind_speed [m/s]、wind_from [度]、thermal_scale、turbulence、cloud_base（省略可）、hour（省略可）、
# thermals（{x, z, r, w, period, t0} の配列、省略時は練習用の固定 6 か所）
func _init(settings: Dictionary = {}) -> void:
	wind_speed = float(settings.get("wind_speed", 0.0))
	wind_from = float(settings.get("wind_from", 0.0)) * PI / 180.0
	thermal_scale = float(settings.get("thermal_scale", 1.0))
	turbulence = float(settings.get("turbulence", 0.5))
	var has_hour: bool = settings.get("hour") != null and float(settings.get("hour")) >= 0.0
	hour = float(settings["hour"]) if has_hour else -1.0
	diurnal = diurnal_factor(hour) if has_hour else 1.0
	if settings.get("cloud_base") != null:
		cloud_base = float(settings["cloud_base"])
	else:
		cloud_base = cloud_base_for_hour(hour) if has_hour else 1350.0
	var to := wind_from + PI
	wdx = sin(to)
	wdz = -cos(to)
	var k := thermal_scale * diurnal
	if k > 0.0:
		var src: Array = settings.get("thermals") if settings.get("thermals") != null else FIXED_THERMALS
		for d in src:
			var t := Thermal.new()
			t.x = float(d["x"])
			t.z = float(d["z"])
			t.r = float(d["r"])
			t.w = float(d["w"]) * k
			t.period = float(d.get("period", 0.0))
			t.t0 = float(d.get("t0", 0.0))
			t.phase = hash1(t.x) * 6.28
			thermals.append(t)


func phase(t: Thermal, time: float, out: Phase) -> Phase:
	return thermal_phase(t, time, cloud_base, out)


# 高度（対地）での平均風の倍率：対数則、10 m で 1.0
func profile(agl: float) -> float:
	var z0 := 0.05
	var h := maxf(1.0, minf(300.0, agl))
	return log(h / z0) / log(10.0 / z0)


# 上昇気流の中心は風に流されて高度とともに風下へずれる
func thermal_center(t: Thermal, agl: float) -> Vector2:
	var drift := wind_speed * profile(agl) * agl / 2.5
	return Vector2(t.x + wdx * drift, t.z + wdz * drift)


# 上昇気流の鉛直速度 [m/s]
func lift(x: float, z: float, agl: float, time: float = 0.0) -> float:
	var w := 0.0
	if thermals.is_empty():
		return 0.0
	var ramp := minf(1.0, maxf(0.0, agl) / 160.0)
	var top := 1.0 - smooth((agl - cloud_base * 0.82) / (cloud_base * 0.18))
	if top <= 0.0:
		return 0.0
	var ph := _ph
	for t in thermals:
		var c := thermal_center(t, agl)
		thermal_phase(t, time, cloud_base, ph)
		if ph.env <= 0.0:
			continue
		var dx := x - c.x - ph.ox
		var dz := z - c.y - ph.oz
		var d := sqrt(dx * dx + dz * dz)
		if d > t.r * 3.2:
			continue
		var reach := 1.0 if ph.top == INF else 1.0 - smooth((agl - ph.top) / 150.0)
		if reach <= 0.0:
			continue
		var core := exp(-(d * d) / (t.r * t.r))
		var rr := d - 1.7 * t.r
		var rw := 0.55 * t.r
		var ring := exp(-(rr * rr) / (rw * rw))
		w += t.w * ph.env * reach * (core - 0.32 * ring)
	# 熱的な一般沈下（気流のない場所はわずかに下降）
	return (w - 0.12 * thermal_scale * diurnal) * ramp * top


# 位置と対地高度 agl における風ベクトル（大気の速度）
func wind(x: float, z: float, agl: float, time: float, out: Wind) -> Wind:
	var m := wind_speed * profile(agl)
	var turb := turbulence * (0.35 + 0.08 * wind_speed) * (0.2 if agl < 2.0 else 1.0)
	var nx := noise1(time * 0.9 + x * 0.004, 1.0) * 0.6 + noise1(time * 2.7 + z * 0.01, 2.0) * 0.4
	var nz := noise1(time * 0.8 + z * 0.004, 3.0) * 0.6 + noise1(time * 2.3 + x * 0.01, 4.0) * 0.4
	var ny := noise1(time * 1.1 + (x + z) * 0.006, 5.0) * 0.7 + noise1(time * 3.1, 6.0) * 0.3
	var l := lift(x, z, agl, time)
	var tb := turb * (1.0 + minf(1.5, absf(l) * 0.35))
	out.x = wdx * m + nx * tb
	out.z = wdz * m + nz * tb
	out.y = l + ny * tb * 0.8 * minf(1.0, agl / 30.0)
	out.lift = l
	out.roll = noise1(time * 1.7 + x * 0.008, 7.0) * tb * 0.05 * minf(1.0, agl / 20.0)
	return out
