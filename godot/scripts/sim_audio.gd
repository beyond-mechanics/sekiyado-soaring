# 効果音：風切り音（対気速度・横滑り）、エンジン（回転数）、車輪の転がり、昇降計の電子音、失速前のバフェット、
# エアブレーキの低い唸り、ウインチ索の振動、索の離脱音。src/audio.js（WebAudio）と同じ考え方。
# 音源ファイルは使わず、起動時に雑音・波形を合成して短いループ（AudioStreamWAV）を作り、
# 毎フレーム音量と再生速度（＝音の高さ・フィルタの中心周波数）だけを変える（GDScript で毎サンプル計算すると重いため）。
class_name SimAudio
extends Node

const RATE := 22050

var enabled := true
var players := {}
var cur := {}          # いまの音量（目標へなめらかに近づける）
var _vario_t := 0.0
var _lfo := 0.0
var jet := false       # ジェット機：ピストンの音の代わりにタービンの音（高い唸りと吸気・排気の音）


func _ready() -> void:
	var noise := _brown(RATE * 2)
	# 風切り音：中心 1000 Hz のバンドパス雑音。再生速度で中心周波数を動かす
	_player("wind", _wav(_filter(noise, 1, 1000.0, 0.7), true))
	_player("roll", _wav(_filter(noise, 0, 160.0, 0.707), true))
	_player("buffet", _wav(_filter(noise, 0, 90.0, 0.707), true))
	_player("brake", _wav(_filter(noise, 1, 220.0, 0.9), true))
	# 索の唸り：55 Hz の三角波
	_player("cable", _wav(_osc(RATE, func(t): return 4.0 * absf(fposmod(t * 55.0, 1.0) - 0.5) - 1.0), true))
	# エンジン：のこぎり波（点火周波数）＋矩形波（プロペラ、減速比 2.43）を 100 Hz 基準で作り、ローパス
	var eng := _osc(RATE, func(t): return (2.0 * fposmod(t * 100.0, 1.0) - 1.0) + (0.35 if fposmod(t * 100.0 / 2.43, 1.0) < 0.5 else -0.35))
	_player("eng", _wav(_filter(eng, 0, 500.0, 0.707), true))
	# 昇降計：600 Hz の正弦波
	_player("vario", _wav(_osc(RATE / 10, func(t): return sin(TAU * 600.0 * t)), true))
	# 索の離脱・索切れ：ローパス雑音を急に減衰
	var cl := _filter(noise.slice(0, RATE / 3), 0, 700.0, 0.707)
	for i in cl.size():
		cl[i] *= exp(-float(i) / RATE / 0.05) * 2.5
	_player("clunk", _wav(cl, false))
	# FLARM の接近警報：2.2 kHz の短い音を 3 回
	# タービン：ファンの高い唸り（1 kHz 基準）と、排気の太い噪音
	var whine := _osc(RATE, func(t): return sin(TAU * 1000.0 * t) * 0.6 + sin(TAU * 2310.0 * t) * 0.25)
	_player("jet_whine", _wav(whine, true))
	_player("jet_roar", _wav(_filter(_brown(RATE * 2), 0, 900.0, 0.6), true))
	var fb := _osc(RATE * 6 / 10, func(t): return sin(TAU * 2200.0 * t) * (1.0 if fposmod(t, 0.2) < 0.11 else 0.0))
	_player("flarm", _wav(fb, false))


func _player(key: String, wav: AudioStreamWAV) -> void:
	var p := AudioStreamPlayer.new()
	p.stream = wav
	p.volume_db = -80.0
	add_child(p)
	if wav.loop_mode != AudioStreamWAV.LOOP_DISABLED:
		p.play()
	players[key] = p
	cur[key] = 0.0


func _brown(n: int) -> PackedFloat32Array:
	var d := PackedFloat32Array()
	d.resize(n)
	var last := 0.0
	for i in n:
		last = (last + 0.02 * (randf() * 2.0 - 1.0)) / 1.02
		d[i] = last * 3.5
	return d


func _osc(n: int, f: Callable) -> PackedFloat32Array:
	var d := PackedFloat32Array()
	d.resize(n)
	for i in n:
		d[i] = f.call(float(i) / RATE)
	return d


# 双二次フィルタ（RBJ）：kind 0 = ローパス、1 = バンドパス。ループのつなぎ目が鳴らないよう 2 周して後半を使う
func _filter(x: PackedFloat32Array, kind: int, f: float, q: float) -> PackedFloat32Array:
	var w := TAU * f / RATE
	var al := sin(w) / (2.0 * q)
	var cw := cos(w)
	var a0 := 1.0 + al
	var b0: float
	var b1: float
	var b2: float
	if kind == 0:
		b0 = (1.0 - cw) / 2.0 / a0
		b1 = (1.0 - cw) / a0
		b2 = b0
	else:
		b0 = al / a0
		b1 = 0.0
		b2 = -al / a0
	var a1 := -2.0 * cw / a0
	var a2 := (1.0 - al) / a0
	var y := PackedFloat32Array()
	y.resize(x.size())
	var x1 := 0.0
	var x2 := 0.0
	var y1 := 0.0
	var y2 := 0.0
	for pass_ in 2:
		for i in x.size():
			var v := b0 * x[i] + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
			x2 = x1
			x1 = x[i]
			y2 = y1
			y1 = v
			y[i] = v
	return y


func _wav(d: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	var peak := 0.0001
	for v in d:
		peak = maxf(peak, absf(v))
	var bytes := PackedByteArray()
	bytes.resize(d.size() * 2)
	for i in d.size():
		bytes.encode_s16(i * 2, int(clampf(d[i] / peak, -1.0, 1.0) * 32000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_end = d.size()
	return w


func toggle() -> bool:
	enabled = not enabled
	return enabled


func hush() -> void:
	for k in players:
		if k != "clunk":
			players[k].volume_db = -80.0
			cur[k] = 0.0


func clunk(strength := 0.6) -> void:
	if not enabled:
		return
	var p: AudioStreamPlayer = players.clunk
	p.volume_db = linear_to_db(0.9 * strength * 0.5)
	p.play()


func flarm_beep() -> void:
	if not enabled:
		return
	var p: AudioStreamPlayer = players.flarm
	p.volume_db = linear_to_db(0.25)
	p.play()


func _drive(key: String, gain: float, pitch: float, dt: float, tau := 0.1) -> void:
	cur[key] += (gain - cur[key]) * minf(1.0, dt / tau)
	var p: AudioStreamPlayer = players[key]
	p.volume_db = linear_to_db(maxf(cur[key], 1e-5))
	p.pitch_scale = clampf(pitch, 0.05, 16.0)


# 毎フレーム：飛行状態から音の大きさ・高さを決める（数値は src/audio.js と同じ）
func update(dt: float, running: bool, airspeed: float, rpm: float, rolling: bool, te: float, cockpit: bool, vario_on: bool, beta: float, stall: float, brake: float, winch: float, ground_speed: float) -> void:
	if players.is_empty():
		return
	var m := 0.5 if enabled and running else 0.0
	var w := minf(1.0, airspeed / 45.0)
	var slip := minf(1.0, absf(beta) / 0.15)
	_drive("wind", m * w * w * (0.18 if cockpit else 0.32) * (1.0 + slip * 1.2), (250.0 + airspeed * 28.0 + slip * 600.0) / 1000.0, dt)
	# バフェット：7〜9 Hz で揺らす
	_lfo = fposmod(_lfo + dt * (7.0 + airspeed * 0.05), 1.0)
	_drive("buffet", m * minf(1.0, stall * 2.5) * 0.5 * (0.5 + 0.5 * sin(TAU * _lfo)), 1.0, dt, 0.02)
	_drive("brake", m * brake * pow(minf(1.0, airspeed / 30.0), 2.0) * 0.25, 1.0, dt, 0.15)
	_drive("cable", m * minf(1.0, winch / 6000.0) * 0.05, (45.0 + winch / 120.0) / 55.0, dt)
	var on := rpm > 300.0
	# Rotax 912：点火周波数 = rpm/60*2（100 Hz 基準の波形を速めて鳴らす）
	if jet:
		var n1 := minf(1.0, rpm / 5500.0)
		_drive("eng", 0.0, 1.0, dt, 0.15)
		_drive("jet_whine", m * (0.015 + 0.04 * n1 if on else 0.0), 0.25 + 0.9 * n1, dt, 0.3)
		_drive("jet_roar", m * (0.04 + 0.22 * n1 * n1 if on else 0.0) * (0.55 if cockpit else 1.0), 0.6 + 0.6 * n1, dt, 0.3)
	else:
		_drive("jet_whine", 0.0, 1.0, dt, 0.15)
		_drive("jet_roar", 0.0, 1.0, dt, 0.15)
		_drive("eng", m * ((0.05 + 0.1 * minf(1.0, rpm / 5500.0)) if on else 0.0), maxf(20.0, rpm / 30.0) / 100.0, dt, 0.15)
	_drive("roll", m * (minf(0.5, maxf(airspeed, ground_speed) / 20.0) if rolling else 0.0), 1.0, dt, 0.05)
	# 昇降計：上昇でピッ音（強いほど高く速く）、強い下降で低い連続音
	var g := 0.0
	var f := 600.0
	if vario_on and te > 0.25:
		var interval := maxf(0.12, 0.6 - te * 0.09)
		_vario_t = fposmod(_vario_t + dt, interval)
		f = 600.0 + minf(5.0, te) * 140.0
		g = 0.16 if _vario_t < interval * 0.45 else 0.0
	elif vario_on and te < -2.5:
		f = 330.0 + te * 12.0
		g = 0.05
	_drive("vario", m * g, f / 600.0, dt, 0.01)
