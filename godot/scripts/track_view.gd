# 着陸後の結果画面に出す「飛んだ経路」の図。航空写真の上に、着陸前の数分間の航跡を高度で色分けして描き、
# 場周ガイドの点線・接地目標・実際の接地点を重ねる。場周経路の大きさ・高さの配分を振り返るためのもの。
# 右側に「接地点までの距離と高度」の縦断図も描く。
class_name TrackView
extends Control

const MAP := 300.0     # 地図の 1 辺 [px]
const PROF_W := 300.0  # 縦断図の幅 [px]

var layers := []   # MiniMap と同じ写真の重ね（粗い順）：[{tex, rect}]
var track := PackedVector3Array()     # (x, 対地高度, z)
var pattern := PackedVector3Array()   # 場周ガイドの点（高さは目標高度）
var aim := Vector3.INF                # 接地目標（世界座標）
var touch := Vector3.INF              # 接地点
var _c := Vector2.ZERO
var _vs := 3000.0
var _font: Font = ThemeDB.fallback_font


func _init() -> void:
	custom_minimum_size = Vector2(MAP + PROF_W + 30.0, MAP + 28.0)
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	clip_contents = true


# 航跡のうち、接地前の最後の部分（高度 450 m 以下に降りてから）を中心に表示範囲を決める
func setup(p_layers: Array, p_track: PackedVector3Array, p_pattern: PackedVector3Array, p_aim: Vector3, p_touch: Vector3) -> void:
	layers = p_layers
	pattern = p_pattern
	aim = p_aim
	touch = p_touch
	track = PackedVector3Array()
	var start := 0
	for i in range(p_track.size() - 1, -1, -1):
		if p_track[i].y > 450.0:
			start = i
			break
	for i in range(start, p_track.size()):
		track.append(p_track[i])
	var lo := Vector2(INF, INF)
	var hi := -lo
	for p in track:
		lo = lo.min(Vector2(p.x, p.z))
		hi = hi.max(Vector2(p.x, p.z))
	for p in pattern:
		lo = lo.min(Vector2(p.x, p.z))
		hi = hi.max(Vector2(p.x, p.z))
	# 滑走路の近くに降りたときは滑走路の両端も入れる（場外着陸では航跡だけ）
	var near_field := track.size() > 0 and Vector2(track[track.size() - 1].x, track[track.size() - 1].z).length() < 5000.0
	for e in ([-750.0, 750.0] if near_field else []):
		var q: Vector2 = Vector2(-sin(FlightModel.RUNWAY_HEADING), cos(FlightModel.RUNWAY_HEADING)) * float(e)
		lo = lo.min(q)
		hi = hi.max(q)
	if lo.x == INF:
		lo = Vector2(-1000, -1000)
		hi = Vector2(1000, 1000)
	_c = (lo + hi) * 0.5
	_vs = clampf(maxf(hi.x - lo.x, hi.y - lo.y) * 1.15, 2000.0, 40000.0)
	queue_redraw()


func _mp(x: float, z: float) -> Vector2:
	return Vector2(0, 22) + (Vector2(x, z) - (_c - Vector2.ONE * _vs * 0.5)) / _vs * MAP


static func alt_color(h: float) -> Color:
	# 0 m 赤 → 100 m 橙 → 200 m 黄緑 → 300 m 以上 水色
	var stops := [[0.0, Color("#ff5a4a")], [100.0, Color("#ffb347")], [200.0, Color("#b8f06a")], [300.0, Color("#6ad8ff")]]
	if h <= 0.0:
		return stops[0][1]
	for i in stops.size() - 1:
		if h <= stops[i + 1][0]:
			return (stops[i][1] as Color).lerp(stops[i + 1][1], (h - stops[i][0]) / (stops[i + 1][0] - stops[i][0]))
	return stops[-1][1]


func _draw() -> void:
	var tc := Color("#dfe8e4")
	draw_string(_font, Vector2(0, 14), "飛んだ経路（高度で色分け）", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, tc)
	var o := Vector2(0, 22)
	draw_rect(Rect2(o, Vector2(MAP, MAP)), Color(0.12, 0.17, 0.2))
	var view := Rect2(_c - Vector2.ONE * _vs * 0.5, Vector2.ONE * _vs)
	for L in layers:
		var r: Rect2 = L.rect
		var part := view.intersection(r)
		if part.size.x <= 0.0 or part.size.y <= 0.0:
			continue
		var tex: Texture2D = L.tex
		var tw := float(tex.get_width()) / r.size.x
		var th := float(tex.get_height()) / r.size.y
		var src := Rect2((part.position.x - r.position.x) * tw, (part.position.y - r.position.y) * th, part.size.x * tw, part.size.y * th)
		draw_texture_rect_region(tex, Rect2(_mp(part.position.x, part.position.y), part.size / _vs * MAP), src)
	draw_rect(Rect2(o, Vector2(MAP, MAP)), Color(0.06, 0.12, 0.14, 0.25))
	var k := MAP / _vs
	# 滑走路
	draw_set_transform(_mp(0, 0), FlightModel.RUNWAY_HEADING)
	draw_rect(Rect2(-3.0, -750.0 * k, 6.0, 1500.0 * k), Color("#eaffc0"), false, 2.0)
	draw_set_transform(Vector2.ZERO)
	# 場周ガイド
	for i in pattern.size() - 1:
		draw_dashed_line(_mp(pattern[i].x, pattern[i].z), _mp(pattern[i + 1].x, pattern[i + 1].z), Color(1.0, 0.92, 0.6, 0.9), 1.5, 6.0)
	# 航跡（高度で色分け）
	for i in track.size() - 1:
		var a := _mp(track[i].x, track[i].z)
		var b := _mp(track[i + 1].x, track[i + 1].z)
		if Rect2(o, Vector2(MAP, MAP)).has_point(a):
			draw_line(a, b, alt_color(track[i].y), 2.5, true)
	if aim != Vector3.INF:
		var p := _mp(aim.x, aim.z)
		draw_line(p + Vector2(-6, 0), p + Vector2(6, 0), Color("#ffe9a0"), 2.0)
		draw_line(p + Vector2(0, -6), p + Vector2(0, 6), Color("#ffe9a0"), 2.0)
	if touch != Vector3.INF:
		var p := _mp(touch.x, touch.z)
		draw_circle(p, 4.5, Color.WHITE)
		draw_arc(p, 4.5, 0.0, TAU, 12, Color("#143d44"), 1.5, true)
	draw_string(_font, o + Vector2(6, MAP - 8), "1 辺 %.1f km　北が上" % (_vs / 1000.0), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, tc)
	_draw_profile(Vector2(MAP + 30.0, 22.0))


# 縦断図：横軸は接地点までの飛行距離（航跡に沿って）、縦軸は対地高度
func _draw_profile(o: Vector2) -> void:
	var tc := Color("#dfe8e4")
	draw_string(_font, Vector2(o.x, 14), "高度の下がり方（接地点まで）", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, tc)
	var h := MAP - 24.0
	draw_rect(Rect2(o, Vector2(PROF_W, h)), Color(0.04, 0.08, 0.1, 0.6))
	if track.size() < 2:
		return
	var dist := PackedFloat32Array()
	dist.resize(track.size())
	var acc := 0.0
	dist[track.size() - 1] = 0.0
	for i in range(track.size() - 2, -1, -1):
		acc += Vector2(track[i + 1].x - track[i].x, track[i + 1].z - track[i].z).length()
		dist[i] = acc
	var dmax := maxf(1000.0, ceilf(acc / 1000.0) * 1000.0)
	var hmax := 300.0
	for p in track:
		hmax = maxf(hmax, p.y)
	hmax = ceilf(hmax / 100.0) * 100.0
	var pt := func(d: float, a: float) -> Vector2:
		return o + Vector2(PROF_W * (1.0 - d / dmax), h * (1.0 - clampf(a / hmax, 0.0, 1.0)))
	# 目盛り
	var a := 100.0
	while a < hmax:
		var y: Vector2 = pt.call(0.0, a)
		draw_line(Vector2(o.x, y.y), Vector2(o.x + PROF_W, y.y), Color(1, 1, 1, 0.12), 1.0)
		draw_string(_font, Vector2(o.x + 3, y.y - 2), "%d m" % roundi(a), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.55))
		a += 100.0
	var d := 1000.0
	while d < dmax:
		var x: Vector2 = pt.call(d, 0.0)
		draw_line(Vector2(x.x, o.y), Vector2(x.x, o.y + h), Color(1, 1, 1, 0.08), 1.0)
		d += 1000.0
	for i in track.size() - 1:
		draw_line(pt.call(dist[i], track[i].y), pt.call(dist[i + 1], track[i + 1].y), alt_color(track[i].y), 2.0, true)
	draw_string(_font, Vector2(o.x, o.y + h + 16), "← %.1f km" % (dmax / 1000.0), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, tc)
	draw_string(_font, Vector2(o.x + PROF_W - 40, o.y + h + 16), "接地", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, tc)
