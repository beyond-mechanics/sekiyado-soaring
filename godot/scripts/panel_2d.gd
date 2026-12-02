# 計器盤の 2D 描画（cockpit.gd の SubViewport の中）。src/ui/cockpit.js の dial / compassRose / lcd と同じ絵。
# 角度は画面座標（y が下向き、時計回りが正）で、HTML の canvas と同じ。
class_name Panel2D
extends Control

var kind := "glider"
var s: FlightModel.State = null
var alt := 0.0
var avg := 0.0
var font: Font = ThemeDB.fallback_font

const C_BG := Color("#25292c")
const C_BG2 := Color("#2b3034")
const C_RIM := Color("#0b0c0d")
const C_TXT := Color("#e8e8de")


func _ticks(a: float, b: float, step: float, major_every: float, label: Callable) -> Array:
	var t := []
	var v := a
	while v <= b + 1e-6:
		var major := absf(v / major_every - roundf(v / major_every)) < 1e-6
		t.append({"v": v, "major": major, "label": str(label.call(v)) if major and label.is_valid() else ""})
		v += step
	return t


func _text(pos: Vector2, txt: String, size: int, col: Color, align := HORIZONTAL_ALIGNMENT_CENTER) -> void:
	var w := 400.0
	var x := pos.x - w / 2.0 if align == HORIZONTAL_ALIGNMENT_CENTER else pos.x
	draw_string(font, Vector2(x, pos.y + size * 0.36), txt, align, w, size, col)


func _dial(c: Vector2, r: float, label: String, ticks: Array, arcs: Array, text: String, value: float, vmin: float, vmax: float, start := -225.0, sweep := 270.0, col := Color("#f2f2ea")) -> void:
	draw_circle(c, r + 9.0, C_RIM)
	for a in [0.785, 2.356, 3.927, 5.498]:
		draw_circle(c + Vector2(cos(a), sin(a)) * (r + 15.0), 3.5, Color("#55595c"))
	draw_circle(c, r, Color("#181c1f"))
	draw_circle(c + Vector2(-r, -r) * 0.12, r * 0.8, Color(0.14, 0.16, 0.17, 0.5))
	var ang := func(v: float) -> float: return deg_to_rad(start + (v - vmin) / (vmax - vmin) * sweep)
	for t in ticks:
		var a: float = ang.call(t.v)
		var d := Vector2(cos(a), sin(a))
		draw_line(c + d * r * (0.8 if t.major else 0.87), c + d * r * 0.96, Color("#d9d9d0"), 3.0 if t.major else 1.5, true)
		if t.label != "":
			_text(c + d * r * 0.64, str(t.label), int(r * 0.17), C_TXT)
	for arc in arcs:
		draw_arc(c, r * 0.93, ang.call(arc.from), ang.call(arc.to), 24, arc.color, 6.0, true)
	_text(c + Vector2(0, r * 0.36), label, int(r * 0.11), Color("#9aa0a0"))
	if text != "":
		_text(c + Vector2(0, r * 0.6), text, int(r * 0.13), C_TXT)
	var a2: float = ang.call(clampf(value, vmin, vmax))
	var dn := Vector2(cos(a2), sin(a2))
	draw_line(c - dn * r * 0.15, c + dn * r * 0.85, col, 5.0, true)
	draw_circle(c, 8.0, Color("#333333"))
	# ガラスの映り込み
	draw_set_transform(c + Vector2(-r * 0.25, -r * 0.35), -0.5, Vector2(1.0, 0.5))
	draw_circle(Vector2.ZERO, r * 0.6, Color(1, 1, 1, 0.05))
	draw_set_transform(Vector2.ZERO)


func _compass(c: Vector2, r: float, heading: float) -> void:
	draw_circle(c, r, Color("#0d0f11"))
	for i in 36:
		var a := i * PI / 18.0 - heading
		var d := Vector2(sin(a), -cos(a))
		draw_line(c + d * r * 0.96, c + d * r * (0.96 - (0.09 if i % 3 else 0.15)), C_TXT, 2.0)
	var names := ["N", "E", "S", "W"]
	for i in 4:
		var a := i * PI / 2.0 - heading
		_text(c + Vector2(sin(a), -cos(a)) * r * 0.7, names[i], int(r * 0.24), C_TXT)
	draw_rect(Rect2(c.x - 2.0, c.y - r, 4.0, r * 0.24), Color("#f5a623"))


# デジタル昇降計：平均上昇率・QFE 高度・滑空場までの距離と方向
func _lcd(x: float, y: float, w: float, h: float) -> void:
	draw_rect(Rect2(x - 6, y - 6, w + 12, h + 12), C_RIM)
	draw_rect(Rect2(x, y, w, h), Color("#c9d6b8"))
	var ink := Color("#1d261a")
	var L := HORIZONTAL_ALIGNMENT_LEFT
	draw_string(font, Vector2(x + 10, y + 22), "AVG", L, -1, 15, ink)
	draw_string(font, Vector2(x + 10, y + 52), "QFE", L, -1, 15, ink)
	draw_string(font, Vector2(x + 58, y + 26), ("+" if avg >= 0.0 else "") + "%.1f" % avg, L, -1, 26, ink)
	draw_string(font, Vector2(x + 58, y + 56), str(roundi(alt)).lpad(4), L, -1, 26, ink)
	draw_string(font, Vector2(x + 135, y + 26), "m/s", L, -1, 14, ink)
	draw_string(font, Vector2(x + 135, y + 56), "m", L, -1, 14, ink)
	var d := Vector2(s.x, s.z).length()
	var rel := atan2(-s.x, s.z) - s.heading
	draw_string(font, Vector2(x + 10, y + h - 12), "FIELD %.1f km" % (d / 1000.0), L, -1, 15, ink)
	draw_set_transform(Vector2(x + w - 30, y + h / 2.0), rel)
	draw_colored_polygon(PackedVector2Array([Vector2(0, -18), Vector2(9, 10), Vector2(0, 4), Vector2(-9, 10)]), ink)
	draw_set_transform(Vector2.ZERO)


func _draw() -> void:
	draw_rect(Rect2(0, 0, size.x, size.y), C_BG)
	draw_rect(Rect2(8, 8, size.x - 16, size.y - 16), C_BG2)
	if s == null:
		return
	var r := 104.0
	var y := 128.0
	var kmh := s.ias * 3.6
	_dial(Vector2(128, y), r, "km/h", _ticks(40, 280, 10, 40, func(v): return int(v)),
		[{"from": 65, "to": 90, "color": Color("#e6e6e6")}, {"from": 90, "to": 200, "color": Color("#4caf50")}, {"from": 200, "to": 280, "color": Color("#e3c54a")}], "", kmh, 40, 280, -225, 315)
	_dial(Vector2(380, y), r, "TE VARIO m/s", _ticks(-5, 5, 0.5, 1, func(v): return int(absf(v))), [], ("+" if s.te >= 0.0 else "") + "%.1f" % s.te, s.te, -5, 5, 180, 180, Color("#f5f0c0"))
	_dial(Vector2(632, y), r, "ALT QFE x100 m", _ticks(0, 1000, 20, 100, func(v): return int(v / 100)), [], "%d m" % roundi(alt), fposmod(alt, 1000.0), 0, 1000, -90, 360)
	if kind == "dimona":
		_dial(Vector2(884, y), r, "RPM x1000", _ticks(0, 6000, 250, 1000, func(v): return int(v / 1000)),
			[{"from": 1400, "to": 5500, "color": Color("#4caf50")}, {"from": 5500, "to": 5800, "color": Color("#e3c54a")}], "", s.rpm, 0, 6000)
	else:
		_compass(Vector2(884, y), 92.0, s.heading)
	# 下の段：デジタル昇降計、無線機、FLARM 表示（飾り）
	_lcd(40, 268, 230, 128)
	draw_rect(Rect2(318, 286, 260, 84), C_RIM)
	draw_rect(Rect2(324, 292, 248, 72), Color("#1a1d1f"))
	var L := HORIZONTAL_ALIGNMENT_LEFT
	draw_string(font, Vector2(338, 338), "COM", L, -1, 26, Color("#ff9d3a"))
	draw_string(font, Vector2(500, 320), "VOL", L, -1, 13, Color("#8b8f92"))
	draw_string(font, Vector2(540, 320), "SQ", L, -1, 13, Color("#8b8f92"))
	draw_circle(Vector2(720, 330), 52, C_RIM)
	for i in 12:
		draw_circle(Vector2(720, 330) + Vector2(sin(i / 12.0 * TAU), -cos(i / 12.0 * TAU)) * 38.0, 5, Color("#28402b"))
	_text(Vector2(720, 330), "FLARM", 12, Color("#9aa0a0"))
	var lc := Color("#d9d9d0")
	if kind != "dimona":
		draw_string(font, Vector2(820, 300), "TRIM %d" % roundi(s.trim * 3.6), L, -1, 13, lc)
		if s.brake > 0.0:
			draw_string(font, Vector2(820, 324), "AIRBRAKE OUT", L, -1, 13, lc)
	else:
		draw_string(font, Vector2(820, 300), "THR %d%%" % roundi(s.throttle * 100.0), L, -1, 14, lc)
		draw_string(font, Vector2(820, 324), "ENGINE RUN" if s.engine_on else "ENGINE OFF", L, -1, 14, lc)
