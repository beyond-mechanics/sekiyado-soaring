# 大きな荷重で視界が狭くなる（グレーアウト）／マイナス荷重で赤くなる（レッドアウト）。
# 体が慣れる時間を入れて、荷重が数秒続いたときだけ効く（瞬間的な突風では出ない）。
# 目安：+5 G から周辺が暗くなりはじめ、+8 G を続けると視野が大きく狭まる。−2.5 G を下回ると赤くかすむ。
class_name GVignette
extends CanvasLayer

var _rect: ColorRect
var _mat: ShaderMaterial
var _grey := 0.0
var _red := 0.0


func _init() -> void:
	layer = 0   # HUD（layer 1）より下：計器の文字は読めるまま
	_rect = ColorRect.new()
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mat = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
uniform float grey = 0.0;
uniform float red = 0.0;
void fragment() {
	vec2 p = (UV - 0.5) * vec2(1.6, 1.0);
	float r = length(p);
	float edge = mix(1.3, 0.12, grey);              // 暗くなりはじめる半径
	float k = smoothstep(edge, edge + 0.45, r);
	float dark = clamp(k + grey * grey * 0.35, 0.0, 1.0) * clamp(grey * 1.6, 0.0, 1.0);
	vec3 col = mix(vec3(0.0), vec3(0.45, 0.02, 0.02), clamp(red * 1.5, 0.0, 1.0));
	COLOR = vec4(col, max(dark, red * (0.25 + 0.5 * smoothstep(0.2, 1.0, r))));
}
"""
	_mat.shader = sh
	_rect.material = _mat
	add_child(_rect)
	_rect.visible = false


func update(g: float, dt: float, on: bool) -> void:
	if not on:
		_grey = 0.0
		_red = 0.0
	else:
		var target_grey := clampf((g - 5.0) / 4.0, 0.0, 1.0)
		var target_red := clampf((-g - 2.5) / 2.0, 0.0, 1.0)
		# 悪くなるのはゆっくり（約 3 秒）、戻るのは少し早く（約 1.5 秒）
		_grey += (target_grey - _grey) * minf(1.0, dt / (3.0 if target_grey > _grey else 1.5))
		_red += (target_red - _red) * minf(1.0, dt / (2.0 if target_red > _red else 1.2))
	_rect.visible = _grey > 0.01 or _red > 0.01
	if _rect.visible:
		_mat.set_shader_parameter("grey", _grey)
		_mat.set_shader_parameter("red", _red)
