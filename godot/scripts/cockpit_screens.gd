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
