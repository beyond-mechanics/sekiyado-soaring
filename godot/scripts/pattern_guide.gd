# 場周経路ガイド（RWY 18 に降りる練習用）：空に点線の経路と、チェックポイント・ベース旋回・最終旋回の門（目標高度 ±15 m の枠）を出し、
# いまどの区間にいて目標高度より何 m 高い・低いかを画面に出す。門を通った高度は着陸後の評価に載せる。
#
# 関宿滑空場は滑走路の両側に場周経路がある（運輸安全委員会 AA2006-2-2 の報告書：RWY 18 の東側場周経路、
# ダウンウインドのクラブハウス横に高度約 200 m のチェックポイント）。それ以外の位置・高度は練習用の目安で、
# 実際の運用はクラブの規定に従うこと。
class_name PatternGuide
extends Node3D

const OFFSET := 450.0   # ダウンウインドの滑走路中心線からの距離 [m]
const GATE_W := 70.0    # 門の幅 [m]
const GATE_H := 30.0    # 門の高さ（目標高度 ±15 m）
# 滑走路座標（along：RWY 36 の向き＝北が正、cross：東が正。cross は OFFSET に対する割合）と、滑空場の標高からの高さ [m]
const POINTS := [
	{"name": "ダウンウインド", "along": -400.0, "cross": 1.0, "alt": 220.0},
	{"name": "チェックポイント", "along": 0.0, "cross": 1.0, "alt": 200.0},
	{"name": "ベース旋回", "along": 1250.0, "cross": 1.0, "alt": 150.0},
	{"name": "最終旋回", "along": 1250.0, "cross": 0.0, "alt": 110.0},
	{"name": "接地目標", "along": 600.0, "cross": 0.0, "alt": 0.0},
]
const LEGS := ["ダウンウインド", "ダウンウインド", "ベース", "ファイナル"]

var side := 1.0   # 1＝東側（左回り）、-1＝西側（右回り）
var field_h := 0.0
var pts := PackedVector3Array()   # 世界座標（高さは目標高度）
var passed := {}   # 門の名前 → 通ったときの高度（対地）
var _seg := -1
var labels := {}   # 門の番号 → Label3D（次に向かう門だけ名前を出し、重なって読めなくならないように）


static func fwd() -> Vector3:
	return Vector3(sin(FlightModel.RUNWAY_HEADING), 0.0, -cos(FlightModel.RUNWAY_HEADING))


static func right() -> Vector3:
	return Vector3(cos(FlightModel.RUNWAY_HEADING), 0.0, sin(FlightModel.RUNWAY_HEADING))


func world(along: float, cross: float, alt: float) -> Vector3:
	var p := fwd() * along + right() * cross
	p.y = field_h + alt
	return p


func build(height: Callable, p_side: String) -> void:
	for c in get_children():
		c.queue_free()
	side = -1.0 if p_side == "west" else 1.0
	field_h = height.call(0.0, 0.0)
	pts.clear()
	labels.clear()
	for p in POINTS:
		pts.append(world(p.along, p.cross * OFFSET * side, p.alt))
	reset()
	var line := StandardMaterial3D.new()
	line.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	line.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	line.albedo_color = Color(1.0, 0.86, 0.35, 0.75)
	line.no_depth_test = false
	# 点線の経路：12 m の棒を 30 m おきに
	var dash := BoxMesh.new()
	dash.size = Vector3(1.2, 0.5, 12.0)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = dash
	var xs := []
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var n := int(a.distance_to(b) / 30.0)
		for k in n:
			var p := a.lerp(b, (k + 0.5) / n)
			xs.append(Transform3D(Basis.looking_at(b - a, Vector3.UP), p))
	mm.instance_count = xs.size()
	for i in xs.size():
		mm.set_instance_transform(i, xs[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = line
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)
	# 門（チェックポイント・ベース旋回・最終旋回）：目標高度 ±15 m の枠と、地面からの柱
	var frame := line.duplicate() as StandardMaterial3D
	frame.albedo_color = Color(1.0, 0.95, 0.6, 0.9)
	var post := line.duplicate() as StandardMaterial3D
	post.albedo_color = Color(1.0, 0.95, 0.6, 0.35)
	for i in [1, 2, 3]:
		var g := Node3D.new()
		var dir := (pts[i + 1] - pts[i - 1]) * Vector3(1, 0, 1) if i == 2 else (pts[i] - pts[i - 1]) * Vector3(1, 0, 1)
		if i == 3:
			dir = (pts[4] - pts[3]) * Vector3(1, 0, 1)
		g.transform = Transform3D(Basis.looking_at(dir.normalized(), Vector3.UP), pts[i])
		add_child(g)
		for e in [[Vector3(0, GATE_H / 2, 0), Vector3(GATE_W, 0.8, 0.8)], [Vector3(0, -GATE_H / 2, 0), Vector3(GATE_W, 0.8, 0.8)],
				[Vector3(GATE_W / 2, 0, 0), Vector3(0.8, GATE_H, 0.8)], [Vector3(-GATE_W / 2, 0, 0), Vector3(0.8, GATE_H, 0.8)]]:
			var b := BoxMesh.new()
			b.size = e[1]
			var mi := MeshInstance3D.new()
			mi.mesh = b
			mi.position = e[0]
			mi.material_override = frame
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			g.add_child(mi)
		var pb := BoxMesh.new()
		var ph: float = POINTS[i].alt - GATE_H / 2
		pb.size = Vector3(0.6, ph, 0.6)
		var pm := MeshInstance3D.new()
		pm.mesh = pb
		pm.position = Vector3(0, -GATE_H / 2 - ph / 2, 0)
		pm.material_override = post
		pm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		g.add_child(pm)
		labels[i] = _label("%s\n%d m" % [POINTS[i].name, roundi(POINTS[i].alt)], Vector3(0, GATE_H / 2 + 6.0, 0))
		g.add_child(labels[i])
	# 接地目標：滑走路の上の十字
	var aim := Node3D.new()
	aim.position = pts[4]
	add_child(aim)
	for sz in [Vector3(24, 0.3, 2), Vector3(2, 0.3, 24)]:
		var b := BoxMesh.new()
		b.size = sz
		var mi := MeshInstance3D.new()
		mi.mesh = b
		mi.position.y = 0.4
		mi.material_override = frame
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		aim.add_child(mi)
	labels[4] = _label("接地目標", Vector3(0, 8.0, 0))
	aim.add_child(labels[4])


func _label(text: String, pos: Vector3) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.position = pos
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.fixed_size = true
	l.pixel_size = 0.0006
	l.font_size = 40
	l.outline_size = 10
	l.modulate = Color(1.0, 0.95, 0.7)
	l.no_depth_test = true
	return l


func reset() -> void:
	passed.clear()
	_seg = -1


# 始点（「場周経路」モードの開始位置）
func start_point() -> Vector3:
	return pts[0]


# 線分 i 上での位置（0〜1）と、線分からの水平距離
func _project(i: int, p: Vector3, lo := 0.0) -> Vector2:
	var a := Vector2(pts[i].x, pts[i].z)
	var b := Vector2(pts[i + 1].x, pts[i + 1].z)
	var q := Vector2(p.x, p.z)
	var ab := b - a
	var t := (q - a).dot(ab) / ab.length_squared()
	return Vector2(t, q.distance_to(a + ab * clampf(t, lo, 1.0)))


# 毎フレーム：いまの区間・目標高度との差・次の門までの距離を文章で返す（経路から離れていれば戻り方）
func update(p: Vector3, agl: float, airspeed_kmh: float, target_kmh: float) -> String:
	var best := -1
	var best_d := 1e9
	var best_t := 0.0
	for i in pts.size() - 1:
		var pr := _project(i, p, -1.6 if i == 3 else 0.0)
		# 進み具合を優先：前に選んだ線分の次へは進みやすく、戻りにくく
		# ファイナルは延長線上（最終旋回より遠く、「着陸進入」の開始位置など）も含める
		var lo := -1.6 if i == 3 else -0.15
		var d := pr.y + (0.0 if pr.x >= lo and pr.x <= 1.15 else 1e5) + (60.0 if _seg >= 0 and i < _seg else 0.0)
		if d < best_d:
			best_d = d
			best = i
			best_t = pr.x
	for k in labels:
		labels[k].visible = best < 0 or best_d > 350.0 or k == best + 1
	var title := "場周ガイド（RWY 18・%s側）　L で表示切替" % ("東" if side > 0.0 else "西")
	if best < 0 or best_d > 350.0:
		return "%s\n経路の外：ダウンウインドは滑走路の%s側 %d m、高度 %d m" % [title, "東" if side > 0.0 else "西", roundi(OFFSET), roundi(POINTS[1].alt)]
	# 門を通ったら高度を記録（次の線分へ移った瞬間）
	if _seg >= 0 and best == _seg + 1 and best <= 3 and not passed.has(POINTS[best].name):
		passed[POINTS[best].name] = agl
	_seg = best
	var tt := clampf(best_t, 0.0, 1.0)
	var target: float = lerpf(POINTS[best].alt, POINTS[best + 1].alt, tt)
	var diff := agl - target
	var next: String = POINTS[best + 1].name
	var dist := Vector2(p.x - pts[best + 1].x, p.z - pts[best + 1].z).length()
	var hl := "目標どおり" if absf(diff) < 15.0 else ("%d m 高い" % roundi(diff) if diff > 0.0 else "%d m 低い" % roundi(-diff))
	# ダウンウインドは少し遅めでよい（ベース・ファイナルで進入速度に）
	var tk := target_kmh if best >= 2 else target_kmh - 5.0
	var sp := "速度よし" if absf(airspeed_kmh - tk) < 8.0 else ("速度が速い" if airspeed_kmh > tk else "速度が遅い・機首を下げる")
	var tip := ""
	if best == 3:
		tip = "エアブレーキを開いて（A）降下角を深く、接地目標に合わせる" if diff > 15.0 else "エアブレーキを戻して（Q）滑空を伸ばす" if diff < -15.0 else "接地目標を見たまま、速度を保つ"
	elif best == 2:
		tip = "最終旋回は高度 %d m 以上で、浅めのバンクで" % roundi(POINTS[3].alt)
	elif best <= 1:
		tip = "%s側に滑走路を見ながら、高度と位置を確認" % ("左" if side > 0.0 else "右")
	return "%s\n%s：目標 %d m（%s）　%s %d km/h（%s）\n次：%s まで %d m　%s" % [title, LEGS[best], roundi(target), hl, "進入速度" if best >= 2 else "速度", roundi(tk), sp, next, roundi(dist), tip]


# 着陸後の評価に載せる一行
func summary() -> String:
	var parts := PackedStringArray()
	for i in [1, 2, 3]:
		var n: String = POINTS[i].name
		if passed.has(n):
			parts.append("%s %d m（目標 %d）" % [n, roundi(passed[n]), roundi(POINTS[i].alt)])
	return "" if parts.is_empty() else "場周：" + "／".join(parts)
