# 計器盤のデジタル画面（デジタル昇降計・FLARM・無線機・トランスポンダー・エンジン操作盤）を 1 枚のテクスチャに描く。
# cockpit.gd が画面ごとの場所（rects）を決め、0.1 秒ごとに描き直す。
class_name CockpitScreens
extends Control

var rects := {}               # 種類 → Rect2（このテクスチャの中の場所）
var s: FlightModel.State = null
var alt := 0.0
var avg := 0.0
var traffic := PackedVector3Array()   # ほかのグライダーの位置（FLARM）
var kind := "glider"
var font: Font = ThemeDB.fallback_font
var mono: Font

const INK_LCD := Color("#1d261a")
const ORANGE := Color("#ffa040")
const GREEN := Color("#5cff7a")


func _ready() -> void:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["DejaVu Sans Mono", "Consolas", "Menlo", "monospace"])
	mono = f


func _t(pos: Vector2, txt: String, size: int, col: Color, f: Font = null, center := false) -> void:
	var ff := f if f else font
	var x := pos.x
	if center:
		x -= ff.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x / 2.0
	draw_string(ff, Vector2(x, pos.y), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color.BLACK)
	if s == null:
		return
	for k in rects:
		var r: Rect2 = rects[k]
		if has_method("_scr_" + k):
			call("_scr_" + k, r)


# 丸いカラー液晶のデジタル昇降計：左の弧に昇降、真ん中に平均上昇率と高度、下に滑空場の方向
func _scr_lxvario(r: Rect2) -> void:
	var c := r.get_center()
	var R := r.size.x * 0.5
	draw_circle(c, R, Color("#05080c"))
	# 目盛り（-5..+5 を 9 時を 0 として左半分の弧に）
	for i in range(-10, 11):
		var v := i * 0.5
		var a := deg_to_rad(180.0 - v * 18.0)
		var d := Vector2(cos(a), -sin(a))
		var big := i % 2 == 0
		draw_line(c + d * R * (0.80 if big else 0.86), c + d * R * 0.94, Color("#dfe6ea"), 4.0 if big else 2.0, true)
		if big and i % 4 == 0:
			_t(c + d * R * 0.70 + Vector2(-8, 9), str(absi(i / 2)), int(R * 0.12), Color("#dfe6ea"))
	var te := clampf(s.te, -5.0, 5.0)
	var a0 := deg_to_rad(180.0)
	var a1 := deg_to_rad(180.0 - te * 18.0)
	draw_arc(c, R * 0.97, -a0, -a1, 24, Color("#3ad16a") if te > 0 else Color("#e0503a"), 8.0, true)
	var nd := Vector2(cos(a1), -sin(a1))
	draw_line(c + nd * R * 0.35, c + nd * R * 0.93, Color("#ffd23a"), 7.0, true)
	# 平均上昇率の目印（三角）
	var aa := deg_to_rad(180.0 - clampf(avg, -5.0, 5.0) * 18.0)
	var ad := Vector2(cos(aa), -sin(aa))
	var an := Vector2(-ad.y, ad.x)
	draw_colored_polygon(PackedVector2Array([c + ad * R * 0.94, c + ad * R * 0.82 + an * 10, c + ad * R * 0.82 - an * 10]), Color("#5ab4ff"))
	_t(c + Vector2(-R * 0.02, -R * 0.30), "AVG", int(R * 0.11), Color("#8fb8d8"), font, true)
	_t(c + Vector2(R * 0.06, -R * 0.02), ("+" if avg >= 0.0 else "") + "%.1f" % avg, int(R * 0.30), Color.WHITE, mono, true)
	_t(c + Vector2(R * 0.06, R * 0.24), "%d m" % roundi(alt), int(R * 0.15), Color("#e8e8e8"), mono, true)
	var d := Vector2(s.x, s.z).length()
	var rel := atan2(-s.x, s.z) - s.heading
	_t(c + Vector2(R * 0.0, R * 0.52), "%.1f km" % (d / 1000.0), int(R * 0.11), Color("#9fe0a8"), mono, true)
	draw_set_transform(c + Vector2(R * 0.42, R * 0.44), rel)
	draw_colored_polygon(PackedVector2Array([Vector2(0, -16), Vector2(9, 10), Vector2(0, 4), Vector2(-9, 10)]), Color("#9fe0a8"))
	draw_set_transform(Vector2.ZERO)
	_t(c + Vector2(0, -R * 0.56), "MC 1.0", int(R * 0.09), Color("#8a9aa6"), font, true)


# FLARM の表示：周りに 12 個の LED（いまは周りに機体なし＝消灯）、真ん中に電源・GPS の緑
func _scr_flarm(r: Rect2) -> void:
	var c := r.get_center()
	var R := r.size.x * 0.5
	draw_circle(c, R, Color("#0a0b0c"))
	# 周りの機体：3 km 以内なら向き（機首から時計回り 30° ごと）の LED を緑に、近い（500 m 以内・高度差 150 m 以内）なら赤く点滅
	var lit := {}
	if s != null:
		for q in traffic:
			var d := Vector2(q.x - s.x, q.z - s.z)
			var dist := d.length()
			if dist > 3000.0:
				continue
			var rel := wrapf(atan2(d.x, -d.y) - s.heading, 0.0, TAU)
			var k := int(roundf(rel / (TAU / 12.0))) % 12
			var warn := dist < 500.0 and absf(q.y - s.y) < 150.0
			lit[k] = maxi(int(lit.get(k, 0)), 2 if warn else 1)
	for i in 12:
		var a := i / 12.0 * TAU
		var p := c + Vector2(sin(a), -cos(a)) * R * 0.72
		draw_circle(p, R * 0.07, Color("#1e3a22"))
		var lv: int = lit.get(i, 0)
		var on := lv == 1 or (lv == 2 and fmod(s.time, 0.5) < 0.3)
		draw_circle(p, R * 0.045, (Color("#ff4a3a") if lv == 2 else GREEN) if on else Color("#183020"))
	var blink := fmod(s.time, 2.0) < 0.12
	draw_circle(c + Vector2(-R * 0.18, 0), R * 0.06, GREEN)
	draw_circle(c + Vector2(R * 0.18, 0), R * 0.06, GREEN if blink else Color("#1e3a22"))
	_t(c + Vector2(0, R * 0.32), "FLARM", int(R * 0.14), Color("#7d8486"), font, true)


func _lcd_bg(r: Rect2, col: Color) -> void:
	draw_rect(r, Color("#060606"))
	draw_rect(r.grow(-r.size.y * 0.08), col)


# 無線機：使用中と予備の周波数（橙の液晶）
func _scr_radio(r: Rect2) -> void:
	_lcd_bg(r, Color("#140c05"))
	var h := r.size.y
	var w := r.size.x
	_t(r.position + Vector2(w * 0.06, h * 0.64), "130.600", int(h * 0.36), ORANGE, mono)
	_t(r.position + Vector2(w * 0.64, h * 0.36), "STBY", int(h * 0.15), Color("#a56a2a"), font)
	_t(r.position + Vector2(w * 0.64, h * 0.64), "123.450", int(h * 0.20), Color("#d88a3a"), mono)
	_t(r.position + Vector2(w * 0.06, h * 0.86), "VOL 6   SQ", int(h * 0.11), Color("#a56a2a"), font)


# トランスポンダー：スコーク 1200、モード ALT、気圧高度（フライトレベル）
func _scr_xpdr(r: Rect2) -> void:
	_lcd_bg(r, Color("#0b0f0b"))
	var h := r.size.y
	var fl := roundi((s.y * 3.28084) / 100.0)
	_t(r.position + Vector2(h * 0.18, h * 0.62), "1200", int(h * 0.44), GREEN, mono)
	_t(r.position + Vector2(r.size.x * 0.50, h * 0.42), "ALT", int(h * 0.20), GREEN, font)
	_t(r.position + Vector2(r.size.x * 0.50, h * 0.74), "FL%03d" % maxi(fl, 0), int(h * 0.24), Color("#9fe0a8"), mono)
	if fmod(s.time, 3.0) < 0.25:
		_t(r.position + Vector2(r.size.x * 0.82, h * 0.42), "R", int(h * 0.22), GREEN, font)


# Duo Discus T のエンジン操作盤（ターボは引き込んだまま）
func _scr_engine(r: Rect2) -> void:
	_lcd_bg(r, Color("#b9c6a4"))
	var h := r.size.y
	_t(r.position + Vector2(h * 0.3, h * 0.45), "ENG IN", int(h * 0.30), INK_LCD, mono)
	_t(r.position + Vector2(h * 0.3, h * 0.80), "0 rpm  FUEL 13 L", int(h * 0.22), INK_LCD, mono)


# ---------------- ホンダジェットのグラスコックピット（主飛行表示 2 枚と多機能表示） ----------------
# 主飛行表示：真ん中に姿勢（空と地面、ピッチの目盛り、傾きの目盛り）、左に速度の帯（kt）、右に高度の帯（ft）と昇降計、
# 下に方位。実機の画面の複製ではなく、一般的な主飛行表示の並びにならった絵。
func _scr_pfd(r: Rect2) -> void:
	draw_rect(r, Color("#05070a"))
	var w := r.size.x
	var h := r.size.y
	var att := Rect2(r.position + Vector2(w * 0.18, h * 0.06), Vector2(w * 0.60, h * 0.70))
	var c := att.get_center()
	var px_deg := att.size.y / 40.0          # 1° あたりの画素（上下 ±20°）
	var pitch := rad_to_deg(s.pitch)
	var bank := s.bank
	# 空と地面（傾きで回し、ピッチでずらす）。ほかの画面にはみ出さないよう姿勢の枠で切り抜く
	var xf := Transform2D(-bank, c)
	var off := pitch * px_deg
	var big := maxf(w, h) * 1.5
	var box := PackedVector2Array([att.position, Vector2(att.end.x, att.position.y), att.end, Vector2(att.position.x, att.end.y)])
	for half_i in 2:
		var y0 := -big + off if half_i == 0 else off
		var quad := xf * PackedVector2Array([Vector2(-big, y0), Vector2(big, y0), Vector2(big, y0 + big), Vector2(-big, y0 + big)])
		for poly in Geometry2D.intersect_polygons(quad, box):
			draw_colored_polygon(poly, Color("#2a6fd0") if half_i == 0 else Color("#7a4e22"))
	var lines := [[Vector2(-big, off), Vector2(big, off), ""]]
	for k in range(-30, 31, 5):
		if k == 0:
			continue
		var y := off - k * px_deg
		var half := (att.size.x * (0.16 if k % 10 == 0 else 0.08))
		lines.append([Vector2(-half, y), Vector2(half, y), str(absi(k)) if k % 10 == 0 else ""])
	for ln in lines:
		var seg := Geometry2D.clip_polyline_with_polygon(PackedVector2Array([xf * ln[0], xf * ln[1]]), box)
		for sg in seg:
			draw_polyline(sg, Color.WHITE, 2.0)
		var lp: Vector2 = xf * (ln[1] + Vector2(6, 7))
		if ln[2] != "" and att.grow(-14).has_point(lp):
			draw_set_transform(lp, -bank)
			_t(Vector2.ZERO, ln[2], 18, Color.WHITE, mono)
			draw_set_transform(Vector2.ZERO)
	# 傾きの目盛り（上の弧）と機体の印
	var R := att.size.y * 0.42
	for a in [-60, -45, -30, -20, -10, 0, 10, 20, 30, 45, 60]:
		var d := Vector2(sin(deg_to_rad(a)), -cos(deg_to_rad(a)))
		draw_line(c + d * R, c + d * (R + (14 if absi(a) % 30 == 0 else 8)), Color.WHITE, 2.0)
	var bd := Vector2(sin(-bank), -cos(-bank))
	var bn := Vector2(-bd.y, bd.x)
	draw_colored_polygon(PackedVector2Array([c + bd * (R - 2), c + bd * (R - 16) + bn * 8, c + bd * (R - 16) - bn * 8]), Color.WHITE)
	var yel := Color("#ffd23a")
	draw_line(c + Vector2(-att.size.x * 0.30, 0), c + Vector2(-att.size.x * 0.10, 0), yel, 6.0)
	draw_line(c + Vector2(att.size.x * 0.10, 0), c + Vector2(att.size.x * 0.30, 0), yel, 6.0)
	draw_colored_polygon(PackedVector2Array([c, c + Vector2(-26, 14), c + Vector2(26, 14)]), yel)
	# 速度の帯（kt）
	var kt := s.ias * 1.94384
	var tape := Rect2(Vector2(r.position.x + w * 0.03, att.position.y), Vector2(w * 0.13, att.size.y))
	_tape(tape, kt, 10.0, 3.0, 20, true)
	# 高度の帯（ft）と昇降計
	var ft := alt * 3.28084
	var tape2 := Rect2(Vector2(att.end.x + w * 0.02, att.position.y), Vector2(w * 0.14, att.size.y))
	_tape(tape2, ft, 100.0, 0.30, 500, false)
	var vs_fpm := s.vy * 196.85
	var vx := tape2.end.x + w * 0.012
	draw_rect(Rect2(Vector2(vx, att.position.y), Vector2(w * 0.035, att.size.y)), Color("#1a1d22"))
	var vy0 := att.get_center().y - clampf(vs_fpm / 2000.0, -1.0, 1.0) * att.size.y * 0.45
	draw_line(Vector2(vx, att.get_center().y), Vector2(vx + w * 0.035, vy0), Color("#5cff7a"), 3.0)
	_t(Vector2(vx - 4, att.end.y + h * 0.06), "%+d" % roundi(vs_fpm / 10.0) + "0", 18, Color("#5cff7a"), mono)
	# 方位（下）とフラップ・脚の表示
	var hdg := wrapf(rad_to_deg(s.heading), 0.0, 360.0)
	var hy := r.end.y - h * 0.08
	_t(Vector2(c.x, hy), "%03d°" % roundi(hdg), 28, Color.WHITE, mono, true)
	for k in range(-30, 31, 10):
		var hv := roundi(hdg / 10.0) * 10 + k
		var x := c.x + (hv - hdg) * att.size.x / 80.0
		if x > att.position.x and x < att.end.x and absf(x - c.x) > 50.0:
			_t(Vector2(x, hy), str(int(wrapf(hv, 0, 360)) / 10), 18, Color("#c8ccd0"), mono, true)
	_t(r.position + Vector2(w * 0.03, h * 0.97), "GEAR " + ("UP" if s.gear_up else "DN"), 18, Color("#c8ccd0") if s.gear_up else GREEN, mono)
	_t(r.position + Vector2(w * 0.80, h * 0.97), "FLAP %d" % roundi(s.brake * 50.0), 18, Color("#c8ccd0"), mono)


func _scr_pfd2(r: Rect2) -> void:
	_scr_pfd(r)


# 速度・高度の帯：value を真ん中に、step ごとの目盛り（数字は label ごと）
func _tape(t: Rect2, value: float, step: float, px_per_unit: float, label: int, left: bool) -> void:
	draw_rect(t, Color("#1a1d22"))
	var cy := t.get_center().y
	var v0 := floorf((value - t.size.y / 2.0 / px_per_unit) / step) * step
	var v := v0
	while v <= value + t.size.y / 2.0 / px_per_unit:
		var y := cy - (v - value) * px_per_unit
		if y > t.position.y and y < t.end.y and v >= 0.0:
			var x0 := t.end.x if left else t.position.x
			var dx := -12.0 if left else 12.0
			draw_line(Vector2(x0, y), Vector2(x0 + dx, y), Color.WHITE, 2.0)
			if int(roundf(v)) % label == 0:
				_t(Vector2(t.position.x + (6 if left else 18), y + 7), str(int(roundf(v))), 18, Color.WHITE, mono)
		v += step
	var box := Rect2(Vector2(t.position.x - 2, cy - 18), Vector2(t.size.x + 4, 36))
	draw_rect(box, Color.BLACK)
	draw_rect(box, Color.WHITE, false, 2.0)
	_t(Vector2(box.position.x + 6, cy + 10), str(roundi(value)), 26, Color.WHITE, mono)


# 多機能表示：上にエンジン 2 基の N1（ファン回転数 %）と燃料、下に滑空場への方位と距離（北が上の簡単な地図）
func _scr_mfd(r: Rect2) -> void:
	draw_rect(r, Color("#05070a"))
	var w := r.size.x
	var h := r.size.y
	var n1 := s.rpm * 100.0 / 5500.0
	for k in 2:
		var c := r.position + Vector2(w * (0.13 + 0.20 * k), h * 0.22)
		var R := h * 0.13
		draw_arc(c, R, deg_to_rad(150), deg_to_rad(390), 32, Color("#3a3f45"), 6.0)
		var a := deg_to_rad(150 + 240.0 * clampf(n1 / 105.0, 0.0, 1.0))
		draw_arc(c, R, deg_to_rad(150), a, 32, Color.WHITE if s.engine_on else Color("#555"), 6.0)
		draw_line(c, c + Vector2(cos(a), sin(a)) * R, Color.WHITE, 3.0)
		_t(c + Vector2(0, R * 0.9), "%.1f" % n1, 22, GREEN if s.engine_on else Color("#888"), mono, true)
		_t(c + Vector2(0, -R * 1.15), "N1 " + ("L" if k == 0 else "R"), 16, Color("#9aa4ad"), font, true)
	_t(r.position + Vector2(w * 0.55, h * 0.12), "FUEL  1320 LB", 20, Color("#c8ccd0"), mono)
	_t(r.position + Vector2(w * 0.55, h * 0.22), "TAS  %d KT" % roundi(s.airspeed * 1.94384), 20, Color("#c8ccd0"), mono)
	_t(r.position + Vector2(w * 0.55, h * 0.32), "GS   %d KT" % roundi(Vector2(s.vx, s.vz).length() * 1.94384), 20, Color("#c8ccd0"), mono)
	# 地図：自機を真ん中に北が上、滑空場（原点）と滑走路の向き
	var mc := r.position + Vector2(w * 0.5, h * 0.70)
	var mr := h * 0.26
	draw_arc(mc, mr, 0, TAU, 48, Color("#30363c"), 2.0)
	draw_arc(mc, mr * 0.5, 0, TAU, 48, Color("#22272c"), 1.0)
	var range_m := 20000.0
	var d := Vector2(-s.x, -s.z)
	var dist := d.length()
	var p := mc + d / range_m * mr if dist < range_m else mc + d.normalized() * mr
	var rd := Vector2(sin(FlightModel.RUNWAY_HEADING), -cos(FlightModel.RUNWAY_HEADING)) * 6.0
	draw_line(p - rd, p + rd, Color("#e8e8e8"), 4.0)
	_t(p + Vector2(8, -6), "SEKIYADO", 14, Color("#9fe0a8"), font)
	draw_set_transform(mc, s.heading)
	draw_colored_polygon(PackedVector2Array([Vector2(0, -12), Vector2(8, 8), Vector2(0, 3), Vector2(-8, 8)]), Color.WHITE)
	draw_set_transform(Vector2.ZERO)
	_t(r.position + Vector2(w * 0.05, h * 0.96), "%.1f NM  %03d°" % [dist / 1852.0, roundi(wrapf(rad_to_deg(atan2(d.x, -d.y)), 0.0, 360.0))], 18, Color("#9fe0a8"), mono)
	_t(r.position + Vector2(w * 0.80, h * 0.96), "20 KM", 14, Color("#6a737b"), font)
