# 曲技の判定（Extra 330LX）：横転と宙返りを見分けて、終わったときに出来ばえを一言で返す。
# 横転：傾きの累計が ±360° に達して水平に戻る（8 秒以内）。高度の増減と機首方位のずれで評価。
# 宙返り：上昇角 60° 以上 → 頂点で背面（傾きの基準が裏返る）→ 降下角 60° 以上 → 水平に戻る（40 秒以内）。
#   入った高度との差・機首方位のずれ・最大荷重で評価。
class_name FigureJudge
extends RefCounted

var _roll_sum := 0.0
var _roll_t := 0.0
var _roll_y := 0.0
var _roll_h := 0.0
var _prev_bank := 0.0

var _loop_stage := 0               # 0 なし、1 上昇中、2 頂点を越えた、3 降下中
var _loop_t := 0.0
var _loop_y := 0.0
var _loop_h := 0.0
var _loop_gmax := 0.0
var _prev_hv := 0.0
var _pull_y := 0.0                 # 引き起こしを始めた高度（上昇角が小さいうちは毎回更新）
var _started := false


func reset() -> void:
	_roll_sum = 0.0
	_loop_stage = 0
	_started = false


static func _wrap(x: float) -> float:
	return x - TAU * floorf((x + PI) / TAU)


# 1 ステップごとに呼ぶ。言うことがあれば文字列を返す（なければ ""）
func step(s: FlightModel.State, dt: float) -> String:
	if s.on_ground or not s.a.aerobatic:
		reset()
		return ""
	var V := maxf(1.0, Vector3(s.vx, s.vy, s.vz).length())
	var gamma := asin(clampf(s.vy / V, -1.0, 1.0))
	var hv := atan2(s.vx, -s.vz)
	if not _started:
		_started = true
		_prev_bank = s.bank
		_prev_hv = hv
		return ""
	var flipped := absf(_wrap(hv - _prev_hv)) > PI / 2.0 and absf(gamma) > 1.0
	var db := _wrap(s.bank - _prev_bank)
	if flipped:
		db = _wrap(db - PI)            # 宙返りの頂点での基準の裏返りは横転に数えない
	_prev_bank = s.bank
	_prev_hv = hv
	var msg := ""

	# ---- 横転
	if _loop_stage == 0:
		if absf(_roll_sum) < 0.01 and absf(db) > 0.0:
			_roll_t = 0.0
			_roll_y = s.y
			_roll_h = s.heading
		_roll_sum += db
		_roll_t += dt
		if absf(s.bank) < 0.25 and absf(_roll_sum) < 0.6:
			_roll_sum = 0.0            # 水平に戻っただけ
		elif _roll_t > 8.0:
			_roll_sum = 0.0
		elif absf(_roll_sum) > TAU - 0.35 and absf(s.bank) < 0.3:
			var dy := s.y - _roll_y
			var dh := rad_to_deg(absf(_wrap(s.heading - _roll_h)))
			var side := "右" if _roll_sum > 0.0 else "左"
			var grade := "きれい！" if absf(dy) < 30.0 and dh < 15.0 else ("まずまず" if absf(dy) < 80.0 and dh < 35.0 else "もう少し")
			msg = "%s横転 %s（%.1f 秒、高度 %+d m、方位のずれ %d°）" % [side, grade, _roll_t, roundi(dy), roundi(dh)]
			_roll_sum = 0.0

	# ---- 宙返り
	if _loop_stage == 0 and gamma < 0.3:
		_pull_y = s.y
	_loop_t += dt
	_loop_gmax = maxf(_loop_gmax, s.g)
	match _loop_stage:
		0:
			if gamma > 1.05 and absf(s.bank) < 0.6:
				_loop_stage = 1
				_loop_t = 0.0
				_loop_gmax = s.g
				_loop_h = s.heading
				_loop_y = _pull_y
				_roll_sum = 0.0
		1:
			if flipped:
				_loop_stage = 2
			elif gamma < 0.3:
				_loop_stage = 0            # 宙返りにならなかった
		2:
			if gamma < -1.05:
				_loop_stage = 3
		3:
			if gamma > -0.2 and absf(_wrap(s.bank)) < 0.6:
				var dy := s.y - _loop_y
				var dh := rad_to_deg(absf(_wrap(s.heading - _loop_h)))
				var grade := "きれい！" if absf(dy) < 60.0 and dh < 15.0 else ("まずまず" if absf(dy) < 150.0 and dh < 35.0 else "もう少し")
				msg = "宙返り %s（%.0f 秒、最大 %.1f G、方位のずれ %d°）" % [grade, _loop_t, _loop_gmax, roundi(dh)]
				_loop_stage = 0
	if _loop_stage != 0 and _loop_t > 40.0:
		_loop_stage = 0
	return msg
