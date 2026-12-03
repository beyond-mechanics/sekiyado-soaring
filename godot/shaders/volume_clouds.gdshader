// 立体雲（レイマーチング、画質「最高」＝ Forward+ だけ）。src/world/atmospherePass.js の CLOUD_FRAG と同じ考え方。
// 画面いっぱいの板で、深度バッファから地面までの距離を戻し、雲の層（slab）の中を太陽方向の影つきで積分する。
// 雲の分布は clouds.gd の雲の中心から作った分布図（weather：R 雲量、G 厚さ/3000 m、B 雲底/4000 m）。
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, depth_test_disabled, cull_disabled, skip_vertex_transform, fog_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D weather : filter_linear, repeat_disable;
uniform vec3 weather_rect = vec3(-60000.0, -60000.0, 0.00000833333);
uniform sampler3D noise3 : filter_linear, repeat_enable;
uniform vec2 slab = vec2(1000.0, 3000.0);
uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);
uniform vec3 sun_col = vec3(1.6);
uniform vec3 amb_top = vec3(0.4, 0.46, 0.58);
uniform vec3 amb_bot = vec3(0.3, 0.32, 0.34);
uniform vec3 fog_col = vec3(0.7, 0.77, 0.85);
uniform float fog_density = 0.000035;
uniform vec2 wind = vec2(0.0);
uniform int steps = 110;

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

vec4 wx(vec2 xz) {
	return texture(weather, (xz - weather_rect.xy) * weather_rect.z);
}

float density(vec3 p, vec4 w, bool detail, float time) {
	float top = w.g * 3000.0 + 1.0;
	float base = w.b * 4000.0;
	float hf = (p.y - base) / top;
	if (hf < 0.0 || hf > 1.0 || w.r < 0.02) return 0.0;
	vec3 q = p + vec3(wind.x, 0.0, wind.y) * time;
	float n = texture(noise3, q / 1700.0).r * 0.65 + texture(noise3, q / 900.0 + 0.37).r * 0.35;
	// 積雲：底は平ら、上ほど細く、もくもくした輪郭（ノイズで削る）
	float shape = w.r * smoothstep(0.0, 0.05, hf) - hf * 0.5 - smoothstep(0.8, 1.0, hf) * 0.5;
	float dens = shape - (1.0 - n) * 0.62;
	if (detail && dens > -0.1) dens -= (1.0 - texture(noise3, q / 300.0).r) * 0.14 * (1.0 - hf * 0.4);
	return clamp(dens * 4.0, 0.0, 1.0);
}

float ign(vec2 p) {
	return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

void fragment() {
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, max(d, 1e-7), 1.0);
	vp.xyz /= vp.w;
	vec3 cam = CAMERA_POSITION_WORLD;
	vec3 dir = normalize((INV_VIEW_MATRIX * vec4(vp.xyz, 0.0)).xyz);
	float t_scene = d <= 1e-7 ? 1e9 : length(vp.xyz);   // 逆 Z：空は 0
	float t0;
	float t1;
	vec3 col = vec3(0.0);
	float T = 1.0;
	bool hit = true;
	if (abs(dir.y) < 1e-4) {
		hit = cam.y >= slab.x && cam.y <= slab.y;
		t0 = 0.0;
		t1 = 1e9;
	} else {
		float a = (slab.x - cam.y) / dir.y;
		float b = (slab.y - cam.y) / dir.y;
		t0 = max(0.0, min(a, b));
		t1 = max(a, b);
	}
	t1 = min(min(t1, t_scene), 70000.0);
	if (hit && t1 > t0) {
		float t = t0 + clamp(t0 * 0.015, 20.0, 260.0) * ign(FRAGCOORD.xy + fract(TIME) * 37.0);
		float cos_t = dot(dir, sun_dir);
		float phase = 0.75 + 0.9 * pow(max(cos_t, 0.0), 6.0) + 0.25 * cos_t;
		for (int i = 0; i < 160; i++) {
			if (i >= steps || t > t1 || T < 0.02) break;
			float dt = clamp(t * 0.015, 20.0, 260.0);
			vec3 p = cam + dir * t;
			vec4 w = wx(p.xz);
			if (w.r > 0.02) {
				float rho = density(p, w, true, TIME);
				if (rho > 0.001) {
					// 太陽の方向に 4 回だけ調べて、雲の中の影を近似
					float od = 0.0;
					float ls = 45.0;
					for (int k = 0; k < 4; k++) {
						vec3 lp = p + sun_dir * ls;
						od += density(lp, wx(lp.xz), false, TIME) * ls;
						ls *= 2.1;
					}
					float hf = clamp((p.y - w.b * 4000.0) / (w.g * 3000.0 + 1.0), 0.0, 1.0);
					float light_t = exp(-od * 0.02 * 0.6);
					float powder = 1.0 - exp(-rho * 6.0);
					vec3 S = sun_col * 0.85 * phase * light_t * mix(0.6, 1.0, powder) + mix(amb_bot, amb_top, 0.3 + 0.7 * hf);
					S = mix(S, fog_col, 1.0 - exp(-fog_density * t));   // 遠くは霞に溶かす
					float a = 1.0 - exp(-rho * 0.02 * dt);
					col += T * S * a;
					T *= 1.0 - a;
				}
			} else {
				t += dt;   // 雲の無い所は大股で
			}
			t += dt;
		}
	}
	ALBEDO = col;
	ALPHA = 1.0 - T;
}
