# 右上の地図（LOCAL MAP）：航空写真に、上昇気流（ガイド ON のとき）・飛んだ跡・滑走路・自機・風向を重ねる。
# src/main.js の drawMap と同じ絵。北が上。
# 滑走路のまわり約 8 km 四方にいる間はその範囲を固定で表示し、外へ出たら自機を中心に 16 km 四方を動く地図で出す。
# 写真は細かい順に 8 km 四方（約 2 m/画素）→ 50 km 四方（約 16 m/画素）→ 関東一円（約 125 m/画素）を重ねて、
# どこまで飛んでも地図が続くようにする（以前は 8 km の外で「地図の外」になり、地図が広がらなかった）。
class_name MiniMap
extends Control

const S := 260.0
const FAR_VIEW := 16000.0    # 8 km 四方の外での表示範囲の 1 辺 [m]
const ZOOM_SIZE := 4500.0    # 場周の練習中の表示範囲

var photo: Texture2D         # 8 km 四方の写真（結果画面の図でも使う）
var meta := {}
var atmo: Atmo
var s: FlightModel.State
var show_thermals := true
var path := PackedVector2Array()
var _path_t := 0.0
var _ph := Atmo.Phase.new()
var _font: Font = ThemeDB.fallback_font
# 場周の練習中（main.gd が場周ガイドを出しているとき）は滑走路のまわり約 4.5 km 四方に寄せ、場周経路を点線で重ねる
var zoom_in := false
var pattern_pts := PackedVector3Array()
var traffic := PackedVector3Array()   # ほかのグライダー
var _vsize := 0.0            # いま地図に映している範囲の 1 辺 [m]
var _vc := Vector2.ZERO      # その中心（x, z）
var _layers := []            # [{tex, rect}]：粗い順（あとから描くものが上）
var _view: Control           # 地図の部分（はみ出しを切り取る）


func setup(p_photo: Texture2D, p_meta: Dictionary) -> void:
	photo = p_photo
	meta = p_meta
	custom_minimum_size = Vector2(S + 20, S + 44)
	size = custom_minimum_size
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_layers.clear()
	var kp := "res://data/kanto/kanto_overview.jpg"
	var kj := FileAccess.open("res://data/kanto/kanto.json", FileAccess.READ)
	if kj and ResourceLoader.exists(kp):
		var k = JSON.parse_string(kj.get_as_text())
		if k is Dictionary:
			_layers.append({"tex": load(kp), "rect": Rect2(float(k.x0), float(k.z0), float(k.cols) * float(k.tile), float(k.rows) * float(k.tile))})
	var mp := "res://data/terrain_mid.jpg"
	var mj := FileAccess.open("res://data/terrain_mid.json", FileAccess.READ)
	if mj and ResourceLoader.exists(mp):
		var m = JSON.parse_string(mj.get_as_text())
		if m is Dictionary and m.has("rect"):
			_layers.append({"tex": load(mp), "rect": Rect2(float(m.rect[0]), float(m.rect[1]), float(m.rect[2]), float(m.rect[2]))})
	if photo and not meta.is_empty():
		_layers.append({"tex": photo, "rect": _wide_rect()})
	if _view == null:
		_view = Control.new()
		_view.position = Vector2(10, 22)
		_view.size = Vector2(S, S)
		_view.clip_contents = true
		_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_view.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		_view.draw.connect(_draw_map)
		add_child(_view)


func layers() -> Array:
	return _layers


func _wide_rect() -> Rect2:
	return Rect2(float(meta.xmin), float(meta.zmin), float(meta.size), float(meta.size))


func reset_path() -> void:
	path.clear()
	_path_t = 0.0


func tick(dt: float) -> void:
	if s == null or meta.is_empty():
		return
	var full := float(meta.size)
	var wr := _wide_rect()
	var want_c := wr.get_center()
	var want_s := full
	if zoom_in:
		want_c = Vector2(0, -300)
		want_s = ZOOM_SIZE
	elif not wr.grow(-full * 0.06).has_point(Vector2(s.x, s.z)):
		want_c = Vector2(s.x, s.z)
		want_s = FAR_VIEW
	if _vsize <= 0.0:
		_vsize = want_s
		_vc = want_c
	var k := 1.0 - exp(-maxf(dt, 0.0) * 3.0)
	_vsize = lerpf(_vsize, want_s, k)
	_vc = _vc.lerp(want_c, 1.0 - exp(-maxf(dt, 0.0) * (6.0 if want_s == FAR_VIEW else 3.0)))   # 動く地図では自機に速めに付いていく
	_path_t -= dt
	if _path_t <= 0.0 and not s.on_ground:
		_path_t = 1.0
		path.append(Vector2(s.x, s.z))
		if path.size() > 3600:
			path.remove_at(0)
	queue_redraw()
	if _view:
		_view.queue_redraw()


# 世界座標 (x, z) → 地図の部分の中の座標
func _mp(x: float, z: float) -> Vector2:
	var vs := _vsize if _vsize > 0.0 else float(meta.size)
	return (Vector2(x, z) - (_vc - Vector2.ONE * vs * 0.5)) / vs * S


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.08, 0.16, 0.18, 0.88))
	var head := "LOCAL MAP"
	if zoom_in:
		head += "  場周 %.1f km" % (_vsize / 1000.0)
	elif _vsize > float(meta.get("size", 8000.0)) * 1.2:
		head += "  %d km 四方" % roundi(_vsize / 1000.0)
	draw_string(_font, Vector2(10, 16), head, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#b8c8c4"))
	draw_string(_font, Vector2(S - 20, 16), "N ↑", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#b8c8c4"))
	if s == null or meta.is_empty():
		return
	var d := Vector2(s.x, s.z).length()
	var txt := "滑走路中心まで %.2f km" % (d / 1000.0) if d < 10000.0 else "滑走路中心まで %.1f km" % (d / 1000.0)
	if d > 3000.0:
		# 滑走路への方位（真方位）も出す：帰り道の目安
		var brg := posmod(roundi(rad_to_deg(atan2(-s.x, s.z))), 360)
		txt += "（方位 %03d°）" % brg
	draw_string(_font, Vector2(10, S + 38), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color("#dfe8e4"))


func _draw_map() -> void:
	var c := _view
	if s == null or meta.is_empty():
		return
	var vs := _vsize if _vsize > 0.0 else float(meta.size)
	var view := Rect2(_vc - Vector2.ONE * vs * 0.5, Vector2.ONE * vs)
	c.draw_rect(Rect2(Vector2.ZERO, Vector2(S, S)), Color(0.12, 0.17, 0.2))
	# 写真：粗い順に、表示範囲と重なる部分だけを切り出して貼る
	for L in _layers:
		var r: Rect2 = L.rect
		var part := view.intersection(r)
		if part.size.x <= 0.0 or part.size.y <= 0.0:
			continue
		var tex: Texture2D = L.tex
		var tw := float(tex.get_width()) / r.size.x
		var th := float(tex.get_height()) / r.size.y
		var src := Rect2((part.position.x - r.position.x) * tw, (part.position.y - r.position.y) * th, part.size.x * tw, part.size.y * th)
		var dst := Rect2(_mp(part.position.x, part.position.y), part.size / vs * S)
		c.draw_texture_rect_region(tex, dst, src)
	c.draw_rect(Rect2(Vector2.ZERO, Vector2(S, S)), Color("#102a3040"))
	var k := S / vs
	var box := Rect2(Vector2.ZERO, Vector2(S, S))
	# 上昇気流（いま止まっているものは出さない）
	if show_thermals and atmo:
		for t in atmo.thermals:
			atmo.phase(t, s.time, _ph)
			if _ph.env <= 0.05:
				continue
			var a := 0.35 + 0.65 * minf(1.0, _ph.env)
			var p := _mp(t.x + _ph.ox, t.z + _ph.oz)
			var r := maxf(1.5, t.r * k)
			if not box.grow(r).has_point(p):
				continue
			c.draw_circle(p, r, Color(0.953, 0.875, 0.435, 0.2 * a))
			c.draw_arc(p, r, 0.0, TAU, 24, Color(0.902, 0.847, 0.549, a), 1.0, true)
	# 場周経路（点線）
	if zoom_in and pattern_pts.size() >= 2:
		for i in pattern_pts.size() - 1:
			c.draw_dashed_line(_mp(pattern_pts[i].x, pattern_pts[i].z), _mp(pattern_pts[i + 1].x, pattern_pts[i + 1].z), Color(1.0, 0.86, 0.35, 0.95), 1.5, 5.0)
	# 飛んだ跡
	if path.size() >= 2:
		var pts := PackedVector2Array()
		for p in path:
			pts.append(_mp(p.x, p.y))
		pts.append(_mp(s.x, s.z))
		c.draw_polyline(pts, Color("#e9f4cb"), 1.5, true)
	# ほかのグライダー（小さな点）
	for q in traffic:
		var tq := _mp(q.x, q.z)
		if box.has_point(tq):
			c.draw_circle(tq, 2.5, Color("#ffd27a"))
			c.draw_arc(tq, 2.5, 0.0, TAU, 10, Color("#143d44"), 1.0, true)
	# 滑走路（地図の外なら縁に向きの印）
	var rw := _mp(0, 0)
	if box.grow(-4.0).has_point(rw):
		c.draw_set_transform(rw, FlightModel.RUNWAY_HEADING)
		c.draw_rect(Rect2(-2.5, -750.0 * k, 5.0, 1500.0 * k), Color("#eaffc0"), false, 2.0)
		if k < 0.03:   # 広い範囲では滑走路が小さいので丸で囲む
			c.draw_set_transform(rw)
			c.draw_arc(Vector2.ZERO, 7.0, 0.0, TAU, 20, Color("#eaffc0"), 1.5, true)
	else:
		var ctr := Vector2(S, S) * 0.5
		var dir := (rw - ctr).normalized()
		var edge := ctr + dir * (S * 0.5 - 12.0) / maxf(absf(dir.x), absf(dir.y))
		c.draw_set_transform(edge, atan2(dir.x, -dir.y))
		var ar := PackedVector2Array([Vector2(0, -8), Vector2(6, 5), Vector2(-6, 5)])
		c.draw_colored_polygon(ar, Color("#eaffc0"))
		c.draw_set_transform(Vector2.ZERO)
		c.draw_string(_font, edge - dir * 22.0 + Vector2(-8, 4), "滑", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#eaffc0"))
	# 自機（地図の外なら縁に止めて橙色）
	var p := _mp(s.x, s.z)
	var out := not box.has_point(p)
	p = p.clamp(Vector2(6, 6), Vector2(S - 6, S - 6))
	c.draw_set_transform(p, s.heading)
	var tri := PackedVector2Array([Vector2(0, -9), Vector2(6, 7), Vector2(0, 3), Vector2(-6, 7)])
	c.draw_colored_polygon(tri, Color("#f3b07a") if out else Color.WHITE)
	tri.append(tri[0])
	c.draw_polyline(tri, Color("#143d44"), 1.0, true)
	# 風向（矢印は風が吹いていく方向）
	if atmo and atmo.wind_speed > 0.0:
		c.draw_set_transform(Vector2(S - 22, 22), atan2(atmo.wdx, -atmo.wdz))
		var wc := Color("#cfe8ff")
		c.draw_line(Vector2(0, 10), Vector2(0, -10), wc, 2.0, true)
		c.draw_line(Vector2(0, -10), Vector2(-5, -4), wc, 2.0, true)
		c.draw_line(Vector2(0, -10), Vector2(5, -4), wc, 2.0, true)
	c.draw_set_transform(Vector2.ZERO)
