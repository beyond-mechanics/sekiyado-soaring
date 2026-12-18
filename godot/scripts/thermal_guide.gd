# 上昇気流のガイド表示：輪（6 段）と昇っていく粒。src/main.js の makeThermalVisual と同じ。
# 寿命のある気流は、止まっている間は消え、若いうちは泡の先端までしか出ない。輪の濃さは気流の強さ。
class_name ThermalGuide
extends Node3D

const LEVELS := 6
const DOTS := 60

var atmo: Atmo
var height: Callable
var rings := []
var dots := []
var dot_mm: MultiMesh
var _ring_timer := 0.0
var _ph := Atmo.Phase.new()


func build(p_atmo: Atmo, h: Callable) -> void:
	atmo = p_atmo
	height = h
	for c in get_children():
		c.queue_free()
	rings.clear()
	dots.clear()
	_ring_timer = 0.0
	var top := atmo.cloud_base * 0.85
	var tm := TorusMesh.new()
	tm.inner_radius = 0.6 - 0.0055
	tm.outer_radius = 0.6 + 0.0055
	tm.rings = 72
	tm.ring_segments = 4
	for t in atmo.thermals:
		for i in LEVELS:
			var mat := StandardMaterial3D.new()
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mat.cull_mode = BaseMaterial3D.CULL_DISABLED
			mat.albedo_color = Color("f2db89", 0.22)
			var ring := MeshInstance3D.new()
			ring.mesh = tm
			ring.material_override = mat
			ring.scale = Vector3.ONE * t.r
			ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			ring.visible = false
			add_child(ring)
			rings.append({"node": ring, "mat": mat, "t": t, "alt": 120.0 + i * (top - 120.0) / (LEVELS - 1)})
	# 昇っていく粒：気流ごとに 60 個、ひまわりの種の並びで柱の中に散らす
	for t in atmo.thermals:
		for i in DOTS:
			var a := i * 2.399
			var r: float = t.r * sqrt((i + 0.5) / DOTS) * 0.7
			dots.append({"t": t, "ox": cos(a) * r, "oz": sin(a) * r, "alt": float(i) / DOTS * top})
	var quad := QuadMesh.new()
	quad.size = Vector2(4.0, 4.0)
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(1.0, 0.5)
	gt.width = 32
	gt.height = 32
	var dm := StandardMaterial3D.new()
	dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	dm.albedo_texture = gt
	dm.albedo_color = Color("f3df95", 0.75)
	dm.disable_receive_shadows = true
	quad.material = dm
	dot_mm = MultiMesh.new()
	dot_mm.transform_format = MultiMesh.TRANSFORM_3D
	dot_mm.mesh = quad
	dot_mm.instance_count = dots.size()
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = dot_mm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(-50000, -1000, -50000), Vector3(100000, 10000, 100000))
	add_child(mi)


func update(time: float, dt: float) -> void:
	if atmo == null or not visible:
		return
	var top := atmo.cloud_base * 0.85
	_ring_timer -= dt
	if _ring_timer <= 0.0:
		_ring_timer = 0.5
		for r in rings:
			atmo.phase(r.t, time, _ph)
			var on: bool = _ph.env > 0.05 and r.alt < _ph.top
			r.node.visible = on
			if on:
				var c := atmo.thermal_center(r.t, r.alt)
				r.node.position = Vector3(c.x + _ph.ox, height.call(c.x, c.y) + r.alt, c.y + _ph.oz)
				r.node.scale = Vector3.ONE * (r.t.r * Atmo.thermal_width(r.alt / atmo.cloud_base))   # 低い所ほど細い
				r.mat.albedo_color.a = 0.08 + 0.18 * minf(1.0, _ph.env)
	var last = null
	var hidden := Transform3D(Basis.from_scale(Vector3.ZERO), Vector3(0, -1e5, 0))
	for i in dots.size():
		var b: Dictionary = dots[i]
		if b.t != last:
			atmo.phase(b.t, time, _ph)
			last = b.t
		b.alt += dt * 30.0 * maxf(0.3, _ph.env)
		if b.alt > minf(top, _ph.top):
			b.alt = 20.0
		if _ph.env <= 0.05:
			dot_mm.set_instance_transform(i, hidden)
			continue
		var c := atmo.thermal_center(b.t, b.alt)
		dot_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(c.x + _ph.ox + b.ox, height.call(c.x, c.y) + b.alt, c.y + _ph.oz + b.oz)))
