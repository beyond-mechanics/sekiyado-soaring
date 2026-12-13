# 曲技機のスモーク（K キー）：機体の尾から白い煙を出し、空中に残して風で流す。
# 煙の粒は CPUParticles3D（Compatibility でも動く）。粒は丸くぼかした板で、時間とともに広がって薄くなる。
class_name SmokeTrail
extends CPUParticles3D

const LIFE := 14.0


static func create() -> SmokeTrail:
	var p := SmokeTrail.new()
	p.name = "smoke_trail"
	p.amount = 900
	p.lifetime = LIFE
	p.local_coords = false          # 出した煙は空中に残る
	p.emitting = false
	p.one_shot = false
	p.preprocess = 0.0
	p.fixed_fps = 0
	p.draw_order = CPUParticles3D.DRAW_ORDER_VIEW_DEPTH
	p.direction = Vector3(0, 0, 1)
	p.spread = 6.0
	p.initial_velocity_min = 2.0
	p.initial_velocity_max = 4.0
	p.gravity = Vector3(0, 0.15, 0)  # 暖かい煙はわずかに昇る
	p.damping_min = 1.5
	p.damping_max = 2.5
	p.scale_amount_min = 0.9
	p.scale_amount_max = 1.3
	var grow := Curve.new()
	grow.add_point(Vector2(0.0, 0.25))
	grow.add_point(Vector2(0.15, 1.0))
	grow.add_point(Vector2(1.0, 3.2))
	p.scale_amount_curve = grow
	var quad := QuadMesh.new()
	quad.size = Vector2(2.4, 2.4)
	# 濃さは color_ramp の不透明度だけ使い、色は自前のシェーダーで白に固定する（Compatibility では
	# 出たばかりの粒の頂点色が黒になることがあり、StandardMaterial だと黒い玉が見えた）
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 1, 0.8))
	fade.set_color(1, Color(1, 1, 1, 0.0))
	fade.add_point(0.4, Color(1, 1, 1, 0.45))
	p.color_ramp = fade
	var mat := ShaderMaterial.new()
	mat.shader = _shader()
	mat.set_shader_parameter("puff", _puff_texture())
	quad.material = mat
	p.mesh = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p


static func _shader() -> Shader:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled;
uniform sampler2D puff : source_color, filter_linear;
void vertex() {
	// 粒をカメラへ向ける（大きさは粒の変換から）
	vec3 sc = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	mat4 bb = mat4(INV_VIEW_MATRIX[0] * sc.x, INV_VIEW_MATRIX[1] * sc.y, INV_VIEW_MATRIX[2] * sc.z, MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = VIEW_MATRIX * bb;
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}
void fragment() {
	ALBEDO = vec3(0.95, 0.95, 0.94);
	ALPHA = texture(puff, UV).a * COLOR.a;
}
"""
	return sh


# 丸くぼかした煙の粒（白、縁ほど透明）
static func _puff_texture() -> Texture2D:
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	g.add_point(0.55, Color(1, 1, 1, 0.45))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	t.width = 64
	t.height = 64
	return t


# 毎フレーム：尾の位置に置く
func follow(tail: Vector3, on: bool) -> void:
	global_position = tail
	emitting = on
