// 太陽の光芒（ゴッドレイ）とまぶしさ：画面の明るい所（太陽のまわりの空・雲の縁）から太陽の向きへ光の筋を伸ばす。
// 雲・機体・地形が光をさえぎった所は筋が切れて「光芒」になる（画面空間の放射状ぼかし）。
// 太陽そのものが見えているときだけ、画面全体にうっすらとまぶしさ（ベール）と、控えめなレンズのゴーストを足す。
// HUD より下の CanvasLayer に置くので、文字や地図は筋を出さない。
shader_type canvas_item;
render_mode blend_add, unshaded;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform vec2 sun_uv = vec2(0.5);     // 太陽の画面上の位置（画面外でもよい）
uniform vec3 sun_col = vec3(1.0, 0.9, 0.75);
uniform float strength = 0.0;        // 0 で何もしない
uniform float glare = 0.0;           // まぶしさ・ゴーストの強さ
uniform int samples = 32;
uniform float aspect = 1.7778;
uniform float threshold = 0.96;      // これより明るい画素だけが光を出す（表示色の明るさ）

float lum(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

void fragment() {
	vec2 uv = SCREEN_UV;
	vec3 outc = vec3(0.0);
	vec2 to_sun = sun_uv - uv;
	float dist = length(to_sun * vec2(aspect, 1.0));
	if (strength > 0.001) {
		int n = max(samples, 4);
		// 太陽まで全部たどらず、最大で画面の 0.55 倍の長さ（遠くの画素ほど筋は薄い）
		float len = min(1.0, 0.55 / max(dist, 1e-3));
		vec2 stepv = to_sun * len / float(n);
		float j = fract(sin(dot(FRAGCOORD.xy, vec2(12.9898, 78.233))) * 43758.5453);
		vec2 p = uv + stepv * j;   // 毎画素ずらして縞を消す
		// 光を出す明るさの境目は、太陽のあたりの明るさを基準にする（夕方の橙の空でも筋が出るように）
		// 基準は太陽のまわりの輪の明るい方の平均（Compatibility は画面のミップマップが無く、
		// ミップを当てにすると基準が 0 になって雲まで光り、筋が「にじみ」になっていた）
		bool sun_in = sun_uv.x > 0.0 && sun_uv.x < 1.0 && sun_uv.y > 0.0 && sun_uv.y < 1.0;
		float ref = 0.95;
		if (sun_in) {
			float s1 = 0.0, s2 = 0.0;
			for (int k = 0; k < 8; k++) {
				float a = float(k) * 0.7854;
				vec2 o = vec2(cos(a) / aspect, sin(a)) * 0.035;
				float l = lum(textureLod(screen_tex, clamp(sun_uv + o, vec2(0.001), vec2(0.999)), 0.0).rgb);
				s1 += l;
				s2 = max(s2, l);
			}
			ref = mix(s1 / 8.0, s2, 0.6);
		}
		float thr = clamp(ref * 0.96, 0.6, threshold);
		float acc = 0.0;
		float w = 1.0;
		for (int i = 0; i < n; i++) {
			vec3 c = textureLod(screen_tex, clamp(p, vec2(0.001), vec2(0.999)), 0.0).rgb;
			float m = smoothstep(thr, thr + 0.06, lum(c));
			// 太陽に近い光源ほど強く（雲の縁の白は遠いと光らない）
			float ds = length((p - sun_uv) * vec2(aspect, 1.0));
			m *= exp(-ds * 7.0);
			// 画面の外は太陽側の空とみなす（太陽が画面外のときも縁から光が入る）
			if (p.x < 0.0 || p.x > 1.0 || p.y < 0.0 || p.y > 1.0) { m = exp(-ds * 7.0) * 0.25; }
			acc += m * w;
			w *= 0.965;
			p += stepv;
		}
		acc /= float(n);
		float fall = exp(-dist * 1.6);
		outc += sun_col * acc * strength * fall * 2.4;
	}
	if (glare > 0.001) {
		// まぶしさ：太陽の位置を見て、さえぎられていなければ周りをふんわり明るく
		float occ = 0.0;
		for (int k = 0; k < 5; k++) {
			vec2 o = k == 0 ? vec2(0.0) : vec2(cos(float(k) * 1.5708), sin(float(k) * 1.5708)) * vec2(0.006 / aspect, 0.006);
			occ += smoothstep(0.80, 0.97, lum(textureLod(screen_tex, clamp(sun_uv + o, vec2(0.001), vec2(0.999)), 2.0).rgb));
		}
		float g = glare * occ / 5.0;
		outc += sun_col * g * (exp(-dist * 7.0) * 0.12 + exp(-dist * 1.5) * 0.025);
		// レンズのゴースト（太陽 → 画面中心 → 反対側に並ぶ淡い輪）
		vec2 axis = vec2(0.5) - sun_uv;
		for (int k = 0; k < 4; k++) {
			float t = float(k) * 0.55 + 0.6;
			vec2 gp = sun_uv + axis * t;
			float r = 0.025 + 0.035 * float(k % 3);
			float d = length((uv - gp) * vec2(aspect, 1.0));
			float ring = smoothstep(r, r * 0.65, d) * (0.5 + 0.5 * smoothstep(r * 0.4, r, d));
			vec3 tint = k == 0 ? vec3(0.6, 0.8, 1.0) : (k == 1 ? vec3(1.0, 0.75, 0.5) : (k == 2 ? vec3(0.6, 1.0, 0.7) : vec3(0.8, 0.6, 1.0)));
			outc += tint * sun_col * ring * g * 0.035;
		}
	}
	COLOR = vec4(outc, 1.0);
}
