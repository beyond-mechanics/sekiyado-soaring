# 右上の地図（LOCAL MAP）：広域の航空写真に、上昇気流（ガイド ON のとき）・飛んだ跡・滑走路・自機・風向を重ねる。
# src/main.js の drawMap と同じ絵。北が上、地図は地形データの広域（約 8 km 四方）。
class_name MiniMap
extends Control

const S := 260.0

var photo: Texture2D
var meta := {}
var atmo: Atmo
var s: FlightModel.State
var show_thermals := true
var path := PackedVector2Array()
var _path_t := 0.0
var _ph := Atmo.Phase.new()
var _font: Font = ThemeDB.fallback_font


func setup(p_photo: Texture2D, p_meta: Dictionary) -> void:
	photo = p_photo
	meta = p_meta
	custom_minimum_size = Vector2(S + 20, S + 44)
	size = custom_minimum_size
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS


func reset_path() -> void:
	path.clear()
	_path_t = 0.0


func tick(dt: float) -> void:
	if s == null:
		return
	_path_t -= dt
	if _path_t <= 0.0 and not s.on_ground:
		_path_t = 1.0
		path.append(Vector2(s.x, s.z))
		if path.size() > 3600:
			path.remove_at(0)
	queue_redraw()


func _mp(x: float, z: float) -> Vector2:
	return Vector2(10, 22) + Vector2((x - float(meta.xmin)) / float(meta.size) * S, (z - float(meta.zmin)) / float(meta.size) * S)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.08, 0.16, 0.18, 0.88))
	draw_string(_font, Vector2(10, 16), "LOCAL MAP", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#b8c8c4"))
	draw_string(_font, Vector2(S - 20, 16), "N ↑", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("#b8c8c4"))
	if s == null or meta.is_empty():
		return
	var o := Vector2(10, 22)
	if photo:
		draw_texture_rect(photo, Rect2(o, Vector2(S, S)), false)
	draw_rect(Rect2(o, Vector2(S, S)), Color("#102a3040"))
	var k := S / float(meta.size)
	# 上昇気流（いま止まっているものは出さない）
	if show_thermals and atmo:
		for t in atmo.thermals:
			atmo.phase(t, s.time, _ph)
			if _ph.env <= 0.05:
				continue
			var a := 0.35 + 0.65 * minf(1.0, _ph.env)
			var c := _mp(t.x + _ph.ox, t.z + _ph.oz)
			var r := maxf(1.5, t.r * k)
			if not Rect2(o, Vector2(S, S)).grow(r).has_point(c):
				continue
			draw_circle(c, r, Color(0.953, 0.875, 0.435, 0.2 * a))
			draw_arc(c, r, 0.0, TAU, 24, Color(0.902, 0.847, 0.549, a), 1.0, true)
	# 飛んだ跡
	if path.size() >= 2:
		var pts := PackedVector2Array()
		for p in path:
			pts.append(_mp(p.x, p.y))
		pts.append(_mp(s.x, s.z))
		draw_polyline(pts, Color("#e9f4cb"), 1.5, true)
	# 滑走路
	draw_set_transform(_mp(0, 0), FlightModel.RUNWAY_HEADING)
	draw_rect(Rect2(-2.5, -750.0 * k, 5.0, 1500.0 * k), Color("#eaffc0"), false, 2.0)
	# 自機（地図の外なら縁に止めて橙色）
	var p := _mp(s.x, s.z)
	var out := not Rect2(o, Vector2(S, S)).has_point(p)
	p = p.clamp(o + Vector2(6, 6), o + Vector2(S - 6, S - 6))
	draw_set_transform(p, s.heading)
	var tri := PackedVector2Array([Vector2(0, -9), Vector2(6, 7), Vector2(0, 3), Vector2(-6, 7)])
	draw_colored_polygon(tri, Color("#f3b07a") if out else Color.WHITE)
	tri.append(tri[0])
	draw_polyline(tri, Color("#143d44"), 1.0, true)
	# 風向（矢印は風が吹いていく方向）
	if atmo and atmo.wind_speed > 0.0:
		draw_set_transform(o + Vector2(S - 22, 22), atan2(atmo.wdx, -atmo.wdz))
		var wc := Color("#cfe8ff")
		draw_line(Vector2(0, 10), Vector2(0, -10), wc, 2.0, true)
		draw_line(Vector2(0, -10), Vector2(-5, -4), wc, 2.0, true)
		draw_line(Vector2(0, -10), Vector2(5, -4), wc, 2.0, true)
	draw_set_transform(Vector2.ZERO)
	var d := Vector2(s.x, s.z).length()
	draw_string(_font, Vector2(10, S + 38), "滑走路中心まで %.2f km%s" % [d / 1000.0, "（地図の外）" if out else ""], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color("#dfe8e4"))
