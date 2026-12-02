// キャノピーのガラス：正面からは透け、斜めから見るほど空を映す（フレネル）。
// glTF の canopy_glass 材質を、取り込み設定（*.glb.import）でこれに差し替えています。
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, specular_schlick_ggx;

uniform vec3 tint : source_color = vec3(0.10, 0.13, 0.14);
uniform float alpha_face : hint_range(0.0, 1.0) = 0.16;   // 正面から見たときの不透明さ
uniform float alpha_edge : hint_range(0.0, 1.0) = 0.92;   // かすめて見たとき
uniform float fresnel_power = 4.0;

void fragment() {
	float ndv = clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
	float f = pow(1.0 - ndv, fresnel_power);
	ALBEDO = tint;
	METALLIC = 0.0;
	ROUGHNESS = 0.02;
	SPECULAR = 0.9;
	ALPHA = mix(alpha_face, alpha_edge, f);
}
