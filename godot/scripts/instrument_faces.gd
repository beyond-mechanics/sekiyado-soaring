# 丸型計器の文字盤（針は描かない）とコンパスカードの帯を 1 枚のテクスチャ（2048×2048）に描く。
# 文字盤は 512 px 四方のマス（4 列×3 段）、最下段（y=1536〜）はコンパスカードの帯。起動時に 1 回だけ描く。
# 角度はすべて「12 時から時計回り」の度。針の角度も同じ式（angle()）で決めるので、目盛りと針が必ず一致する。
class_name InstrumentFaces
extends Control

const CELL := 512
const COLS := 4
const STRIP := Rect2(0, 1536, 2048, 256)

const C_FACE := Color("#151719")
const C_INK := Color("#ecebe2")
const C_DIM := Color("#9a9e9c")
const C_GREEN := Color("#3fa34d")
const C_YELLOW := Color("#e2c43a")
const C_RED := Color("#d23a2a")
const C_WHITE := Color("#e8e8e8")

# 目盛りの範囲：値 v0..v1 を角度 a0..a1 に（線形）
const SCALES := {
	"asi": [40.0, 280.0, 20.0, 340.0],
	"alt": [0.0, 1000.0, 0.0, 360.0],
	"vario": [-5.0, 5.0, 90.0, 450.0],
	"rpm": [0.0, 7000.0, -135.0, 135.0],
	"map": [10.0, 35.0, -135.0, 135.0],
	"oilt": [50.0, 150.0, -120.0, 120.0],
	"cht": [50.0, 150.0, -120.0, 120.0],
	"fuel": [0.0, 1.0, -60.0, 60.0],
}

var kinds: Array = []          # 描く文字盤（cockpit.gd が決める。順番がマスの番号）
var aircraft := "glider"
var font: Font = ThemeDB.fallback_font


# 速い機体は速度計と回転計の目盛りの範囲が違う（Extra 330・震電・ホンダジェットの予備の速度計）
const SCALES_BY := {
	"extra": {"asi": [50.0, 450.0, 20.0, 340.0], "rpm": [0.0, 3500.0, -135.0, 135.0]},
	"shinden": {"asi": [0.0, 800.0, 20.0, 340.0], "rpm": [0.0, 3500.0, -135.0, 135.0]},
	"hondajet": {"asi": [0.0, 600.0, 20.0, 340.0]},
}


static func scale_of(ac: String, kind: String) -> Array:
	var by: Dictionary = SCALES_BY.get(ac, {})
	return by[kind] if by.has(kind) else SCALES[kind]


static func angle(kind: String, v: float, ac := "") -> float:
	var sc: Array = scale_of(ac, kind)
	var t: float = clampf((v - sc[0]) / (sc[1] - sc[0]), 0.0, 1.0) if kind != "alt" else (v - sc[0]) / (sc[1] - sc[0])
	return sc[2] + (sc[3] - sc[2]) * t


static func cell_rect(i: int) -> Rect2:
	return Rect2((i % COLS) * CELL, (i / COLS) * CELL, CELL, CELL)


func _dir(a: float) -> Vector2:
	var r := deg_to_rad(a)
	return Vector2(sin(r), -cos(r))


func _text(pos: Vector2, txt: String, size: int, col: Color) -> void:
	var w := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	draw_string(font, Vector2(pos.x - w / 2.0, pos.y + size * 0.36), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)


func _ticks(c: Vector2, r: float, kind: String, step: float, major: float, label: Callable, lr := 0.70, size := 40) -> void:
	var sc: Array = scale_of(aircraft, kind)
	var v: float = sc[0]
	while v <= sc[1] + 1e-6:
		var a := angle(kind, v, aircraft)
		var is_major := absf(v / major - roundf(v / major)) < 1e-4
		var d := _dir(a)
		draw_line(c + d * r * (0.80 if is_major else 0.88), c + d * r * 0.97, C_INK, 7.0 if is_major else 3.0, true)
		if is_major and label.is_valid():
			var s: String = str(label.call(v))
			if s != "":
				_text(c + d * r * lr, s, size, C_INK)
		v += step


func _arc(c: Vector2, r: float, kind: String, from: float, to: float, col: Color, w := 14.0) -> void:
	var a0 := deg_to_rad(angle(kind, from, aircraft) - 90.0)
	var a1 := deg_to_rad(angle(kind, to, aircraft) - 90.0)
	draw_arc(c, r, a0, a1, 32, col, w, true)


func _redline(c: Vector2, r: float, kind: String, v: float) -> void:
	var d := _dir(angle(kind, v, aircraft))
	draw_line(c + d * r * 0.78, c + d * r * 0.99, C_RED, 9.0, true)


func _base(c: Vector2, r: float) -> void:
	draw_circle(c, r + 6.0, Color("#060607"))
	draw_circle(c, r, C_FACE)


func _draw() -> void:
	draw_rect(Rect2(0, 0, 2048, 2048), Color("#0b0c0d"))
	for i in kinds.size():
		var rc := cell_rect(i)
		var c := rc.get_center()
		var r := CELL * 0.47
		_base(c, r)
		call("_face_" + str(kinds[i]), c, r)
	_compass_strip()


func _face_asi(c: Vector2, r: float) -> void:
	if aircraft == "shinden":   # 着陸フラップ 160〜、計画最大 750（VNE は推定 720 km/h）
		_arc(c, r * 0.93, "asi", 160, 280, C_WHITE)
		_arc(c, r * 0.93, "asi", 200, 600, C_GREEN)
		_arc(c, r * 0.93, "asi", 600, 720, C_YELLOW)
		_redline(c, r, "asi", 720)
		_ticks(c, r, "asi", 20, 100, func(v): return str(int(v)) if int(v) % 100 == 0 else "", 0.66, 38)
		_text(c + Vector2(0, -r * 0.30), "km/h", 30, C_DIM)
		_text(c + Vector2(0, r * 0.34), "AIRSPEED", 24, C_DIM)
		return
	if aircraft == "hondajet":  # 予備の速度計：運用限界 270 kt ≒ 500 km/h
		_arc(c, r * 0.93, "asi", 150, 300, C_WHITE)
		_arc(c, r * 0.93, "asi", 190, 500, C_GREEN)
		_redline(c, r, "asi", 500)
		_ticks(c, r, "asi", 20, 100, func(v): return str(int(v)) if int(v) % 100 == 0 else "", 0.66, 38)
		_text(c + Vector2(0, -r * 0.30), "km/h", 30, C_DIM)
		_text(c + Vector2(0, r * 0.34), "STBY", 24, C_DIM)
		return
	if aircraft == "extra":
		_arc(c, r * 0.93, "asi", 115, 290, C_GREEN)
		_arc(c, r * 0.93, "asi", 290, 407, C_YELLOW)
		_redline(c, r, "asi", 407)
		_ticks(c, r, "asi", 10, 50, func(v): return str(int(v)) if int(v) % 100 == 0 else "", 0.66, 38)
		_text(c + Vector2(0, -r * 0.30), "km/h", 30, C_DIM)
		_text(c + Vector2(0, r * 0.34), "AIRSPEED", 24, C_DIM)
		return
	if aircraft == "dimona":
		_arc(c, r * 0.93, "asi", 70, 85, C_WHITE)
		_arc(c, r * 0.93, "asi", 85, 180, C_GREEN)
		_arc(c, r * 0.93, "asi", 180, 261, C_YELLOW)
		_redline(c, r, "asi", 261)
	else:
		_arc(c, r * 0.93, "asi", 75, 180, C_GREEN)
		_arc(c, r * 0.93, "asi", 180, 250, C_YELLOW)
		_redline(c, r, "asi", 250)
		# 進入速度の黄色い三角
		var d := _dir(angle("asi", 95, aircraft))
		var p := c + d * r * 0.99
		var n := Vector2(-d.y, d.x)
		draw_colored_polygon(PackedVector2Array([p, p - d * 26 + n * 13, p - d * 26 - n * 13]), C_YELLOW)
	_ticks(c, r, "asi", 10, 20, func(v): return str(int(v)) if int(v) % 40 == 0 else "", 0.66, 38)
	_text(c + Vector2(0, -r * 0.30), "km/h", 30, C_DIM)
	_text(c + Vector2(0, r * 0.34), "AIRSPEED", 24, C_DIM)


func _face_alt(c: Vector2, r: float) -> void:
	_ticks(c, r, "alt", 20, 100, func(v): return str(int(v / 100)) if v < 999 else "", 0.68, 50)
	_text(c + Vector2(0, -r * 0.30), "ALT", 30, C_DIM)
	_text(c + Vector2(0, r * 0.30), "×100 m", 26, C_DIM)
	# 気圧の窓（QNH/QFE）
	draw_rect(Rect2(c.x + r * 0.30, c.y - 22, 110, 44), Color("#050505"))
	draw_string(font, Vector2(c.x + r * 0.30 + 8, c.y + 13), "1013", HORIZONTAL_ALIGNMENT_LEFT, -1, 30, C_INK)


func _face_vario(c: Vector2, r: float) -> void:
	_arc(c, r * 0.93, "vario", 0.0, 5.0, Color("#2f6f3a"), 10.0)
	_arc(c, r * 0.93, "vario", -5.0, 0.0, Color("#7a3030"), 10.0)
	_ticks(c, r, "vario", 0.5, 1.0, func(v): return str(int(absf(v))), 0.68, 46)
	_text(c + Vector2(r * 0.30, -r * 0.34), "UP", 26, C_DIM)
	_text(c + Vector2(r * 0.30, r * 0.34), "DOWN", 26, C_DIM)
	_text(c + Vector2(r * 0.1, 0), "m/s", 30, C_DIM)


func _face_rpm(c: Vector2, r: float) -> void:
	if aircraft == "shinden":   # ハ43：離昇 2900 rpm
		_arc(c, r * 0.93, "rpm", 1800, 2800, C_GREEN)
		_arc(c, r * 0.93, "rpm", 2800, 2900, C_YELLOW)
		_redline(c, r, "rpm", 2900)
		_ticks(c, r, "rpm", 100, 500, func(v): return str(int(v / 100)) if int(v) % 500 == 0 else "", 0.66, 40)
		_text(c + Vector2(0, -r * 0.30), "RPM", 30, C_DIM)
		_text(c + Vector2(0, r * 0.34), "×100", 26, C_DIM)
		return
	if aircraft == "extra":   # プロペラ回転数（定速プロペラ、最大 2700 rpm）
		_arc(c, r * 0.93, "rpm", 1500, 2700, C_GREEN)
		_redline(c, r, "rpm", 2700)
		_ticks(c, r, "rpm", 100, 500, func(v): return str(int(v / 100)) if int(v) % 500 == 0 else "", 0.66, 40)
		_text(c + Vector2(0, -r * 0.30), "RPM", 30, C_DIM)
		_text(c + Vector2(0, r * 0.34), "×100", 26, C_DIM)
		return
	_arc(c, r * 0.93, "rpm", 1400, 5500, C_GREEN)
	_arc(c, r * 0.93, "rpm", 5500, 5800, C_YELLOW)
	_redline(c, r, "rpm", 5800)
	_ticks(c, r, "rpm", 250, 1000, func(v): return str(int(v / 1000)), 0.66, 46)
	_text(c + Vector2(0, -r * 0.30), "RPM", 30, C_DIM)
	_text(c + Vector2(0, r * 0.34), "×1000", 26, C_DIM)


func _face_map(c: Vector2, r: float) -> void:
	_arc(c, r * 0.93, "map", 15, 29, C_GREEN)
	_ticks(c, r, "map", 1, 5, func(v): return str(int(v)), 0.66, 42)
	_text(c + Vector2(0, -r * 0.30), "MAN PRESS", 24, C_DIM)
	_text(c + Vector2(0, r * 0.34), "inHg", 26, C_DIM)


func _face_oilt(c: Vector2, r: float) -> void:
	_arc(c, r * 0.93, "oilt", 90, 110, C_GREEN)
	_arc(c, r * 0.93, "oilt", 50, 90, C_YELLOW)
	_redline(c, r, "oilt", 130)
	_ticks(c, r, "oilt", 10, 50, func(v): return str(int(v)), 0.66, 40)
	_text(c + Vector2(0, -r * 0.28), "OIL", 30, C_DIM)
	_text(c + Vector2(0, r * 0.34), "°C", 28, C_DIM)


func _face_cht(c: Vector2, r: float) -> void:
	_arc(c, r * 0.93, "cht", 75, 120, C_GREEN)
	_arc(c, r * 0.93, "cht", 120, 135, C_YELLOW)
	_redline(c, r, "cht", 135)
	_ticks(c, r, "cht", 10, 50, func(v): return str(int(v)), 0.66, 40)
	_text(c + Vector2(0, -r * 0.28), "CHT", 30, C_DIM)
	_text(c + Vector2(0, r * 0.34), "°C", 28, C_DIM)


func _face_fuel(c: Vector2, r: float) -> void:
	_arc(c, r * 0.93, "fuel", 0.0, 0.12, C_RED)
	_ticks(c, r, "fuel", 0.125, 0.5, func(v): return "E" if v < 0.1 else ("F" if v > 0.9 else "½"), 0.66, 50)
	_text(c + Vector2(0, r * 0.30), "FUEL", 30, C_DIM)


# 旋回計（ターンコーディネーター）：飛行機の印と玉は Godot の立体で動かす。ここは目盛りと文字だけ
func _face_slip(c: Vector2, r: float) -> void:
	for a in [-90.0, -70.0, 70.0, 90.0]:
		var d := _dir(a)
		draw_line(c + d * r * 0.78, c + d * r * 0.97, C_INK, 8.0, true)
	_text(c + _dir(-80) * r * 0.62, "L", 44, C_INK)
	_text(c + _dir(80) * r * 0.62, "R", 44, C_INK)
	_text(c + Vector2(0, -r * 0.45), "TURN COORDINATOR", 22, C_DIM)
	_text(c + Vector2(0, r * 0.22), "2 MIN", 26, C_DIM)
	# 玉の管（下の弧）
	draw_arc(c + Vector2(0, -r * 0.9), r * 1.45, deg_to_rad(90 - 17), deg_to_rad(90 + 17), 24, Color("#30363a"), 44.0, true)
	draw_line(c + Vector2(-26, r * 0.47), c + Vector2(-26, r * 0.62), C_INK, 4.0)
	draw_line(c + Vector2(26, r * 0.47), c + Vector2(26, r * 0.62), C_INK, 4.0)


# コンパスカードの帯：方位 h の文字を x = (1 - h/360)·幅 に（カードの円筒の外側から読むと正しい向きになる）
func _compass_strip() -> void:
	draw_rect(STRIP, Color("#101112"))
	var names := {0: "N", 90: "E", 180: "S", 270: "W"}
	for h in range(0, 360, 5):
		var x := STRIP.position.x + (1.0 - h / 360.0) * STRIP.size.x
		var big := h % 30 == 0
		draw_line(Vector2(x, STRIP.position.y + 6), Vector2(x, STRIP.position.y + (60 if big else 36)), C_INK, 5.0 if big else 2.5)
		if big:
			var s: String = names[h] if names.has(h) else str(h / 10)
			var col := Color("#ff9a30") if h == 0 else C_INK
			_text(Vector2(x, STRIP.position.y + 140), s, 96 if names.has(h) else 80, col)
			if h == 0:
				_text(Vector2(x + STRIP.size.x, STRIP.position.y + 140), s, 96, col)
