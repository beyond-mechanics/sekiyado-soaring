// 川面・池：空を映す水面。src/world/scenery.js の川面（MeshPhysicalMaterial＋動く 2 層の法線）と同じ考え方。
// 岸は水域マスク（OSM の輪郭を少しぼかしたもの）で透明にして、航空写真の川筋になじませる。
// 空の映り込みはフレネル（浅い角度ほど強く映る）で自前に足す（Compatibility でも同じ見た目になるように）。
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_schlick_ggx;

uniform sampler2D wave_a : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D wave_b : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D water_mask : filter_linear_mipmap, repeat_disable;
uniform vec3 mask_rect = vec3(-4000.0, -4000.0, 0.000125);   // x, z の左上と 1/幅
uniform float mask_on = 0.0;
uniform vec3 deep_color = vec3(0.016, 0.034, 0.036);          // 線形
uniform vec3 sky_top = vec3(0.06, 0.18, 0.5);
uniform vec3 sky_horizon = vec3(0.45, 0.55, 0.66);
uniform vec2 flow = vec2(0.0, 0.02);                          // 水の流れ（m/s 程度）
// 太陽のきらめき（main.gd の _set_sun から。sun_col は太陽光の色×強さ）
uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);
uniform vec3 sun_col = vec3(1.0);

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = wpos.xz;
	float dist = length(CAMERA_POSITION_WORLD - wpos);
	// 波：向きと速さの違う 2 層。遠くは細かな波が平均されて鏡に近づく
	vec2 na = texture(wave_a, p / 24.0 + flow * TIME * 0.05).xy * 2.0 - 1.0;
	vec2 nb = texture(wave_b, p / 9.0 + vec2(-0.007, 0.009) * TIME).xy * 2.0 - 1.0;
	float calm = 1.0 - smoothstep(150.0, 2500.0, dist) * 0.8;
	vec2 n2 = (na + nb * 0.75) * 0.16 * calm;
	vec3 wn = normalize(vec3(n2.x, 1.0, n2.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
	// 空の映り込み（フレネル）
	vec3 v = normalize(CAMERA_POSITION_WORLD - wpos);
	vec3 r = reflect(-v, wn);
	float cosv = clamp(dot(wn, v), 0.0, 1.0);
	float fres = 0.02 + 0.98 * pow(1.0 - cosv, 5.0);
	vec3 sky = mix(sky_horizon, sky_top, pow(clamp(r.y, 0.0, 1.0), 0.5));
	ALBEDO = deep_color;
	// 太陽の映り込み：波の向きで細かくきらめく鋭い光と、その周りのにじみ
	float rs = max(dot(r, sun_dir), 0.0);
	vec3 glint = sun_col * (pow(rs, 900.0) * 14.0 + pow(rs, 60.0) * 0.35) * (0.3 + 0.7 * fres);
	EMISSION = sky * fres * 0.9 + glint;
	ROUGHNESS = 0.06;
	METALLIC = 0.0;
	SPECULAR = 0.5;
	float m = mask_on > 0.5 ? smoothstep(0.2, 0.7, texture(water_mask, (p - mask_rect.xy) * mask_rect.z).r) : 1.0;
	ALPHA = clamp(mix(0.82, 0.97, fres), 0.0, 1.0) * m;
}
