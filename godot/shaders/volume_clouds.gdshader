// 立体雲（レイマーチング、画質「最高」＝ Forward+ だけ）。
// 画面いっぱいの板で、深度バッファから地面までの距離を戻し、雲の層（slab）の中を太陽方向の影つきで積分する。
// 雲の分布は clouds.gd の雲の中心から作った分布図（weather：R 雲量、G 厚さ/3000 m、B 雲底/4000 m）。
//
// 2026-12-16 作り直し（目標：映画・紹介映像のような空撮の雲）
//  形：雲量の分布をドーム（中心ほど高い）にし、大きなこぶ（Perlin-Worley）→ 中くらいのもくもく（Worley）→
//      細かい縁の順に削る。底は平らで、上と横はカリフラワー状。
//  光：多重散乱の近似（消散を弱めた 3 段の重ね合わせ、Wrenninge 2013 / Hillaire 2016）、
//      前方と後方の 2 つの山の位相関数（逆光で縁が銀色に光る）、上にある雲で空の光が遮られる分、
//      地面からの照り返し（雲底が少し暖色に）、低い太陽では雲の上側が金色に。
//  参考にした考え方：Tailfin（MIT、felixpy/tailfin）の cloud-scattering.ts。コードは写していない。
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, depth_test_disabled, cull_disabled, skip_vertex_transform, fog_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D weather : filter_linear, repeat_disable;
uniform vec3 weather_rect = vec3(-60000.0, -60000.0, 0.00000833333);
uniform sampler3D big3 : filter_linear, repeat_enable;      // 大きなうねり（Perlin 64³）
uniform sampler3D noise3 : filter_linear, repeat_enable;    // もくもく（逆 Worley 128³）
uniform sampler3D detail3 : filter_linear, repeat_enable;   // 縁の細かいこぶ（逆 Worley 64³）
uniform vec2 slab = vec2(1000.0, 3000.0);
uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);
uniform vec3 sun_col = vec3(1.6);
uniform vec3 amb_top = vec3(0.4, 0.46, 0.58);
uniform vec3 amb_bot = vec3(0.3, 0.32, 0.34);
uniform vec3 ground_col = vec3(0.16, 0.15, 0.12);
uniform vec3 fog_col = vec3(0.7, 0.77, 0.85);
uniform float fog_density = 0.000035;
uniform float golden = 0.0;     // 0〜1：太陽が低いほど 1（雲の上側を金色に）
uniform vec2 wind = vec2(0.0);
uniform int steps = 128;
uniform float sigma = 0.045;    // 雲の消散係数 [1/m]（濃さ 1 のとき）
uniform float tower = 0.5;      // 0：従来の丸いドーム（縁へ薄く伸びて円盤・レンズのように見えた）、1：半球（横が立ちすぎて箱のよう）。中間が積雲らしい

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

vec4 wx(vec2 xz) {
	return texture(weather, (xz - weather_rect.xy) * weather_rect.z);
}

// 雲量（0〜1）から、その場所の雲頂の高さ（雲の厚さに対する割合）。
// 従来の pow(cn, 0.7) は縁へなだらかに薄くなり、横から見ると空飛ぶ円盤のようだった。
// 積雲は雲底から横がほぼ垂直に立ち上がり、頭が丸い（カリフラワー）ので、縁の内側ですぐ高くなるようにする
float dome_top(float cn) {
	// 分布図の雲量は中心からの距離のガウス（clouds の lump：f = exp(-1.6 q)、q＝(r/R)²）なので、q に戻して半球にする
	float f = clamp((cn * 0.8 + 0.12) / 0.95, 1e-3, 1.0);
	float q = -log(f) / 1.6;
	float hemi = sqrt(max(0.0, 1.0 - q / 1.29));
	return mix(pow(cn, 0.7), hemi, tower);
}

float remap(float v, float a, float b, float c, float d) {
	return c + (v - a) / max(b - a, 1e-4) * (d - c);
}

// lod：0 = 近い（細部まで）、1 = 遠い（形だけ）
// 形の考え方：雲量 → その場所の雲の高さ（中心が高い丸いドーム）。表面をこぶのノイズで外へ押し出して
// カリフラワーにし、底は平らに切る。濃さは表面から内側へ急に上がる（毛羽立たない、くっきりした輪郭）。
float density(vec3 p, vec4 w, float lod, float time) {
	float top = w.g * 3000.0 + 1.0;
	float base = w.b * 4000.0;
	float hf = (p.y - base) / top;
	if (hf < 0.0 || hf > 1.15 || w.r < 0.05) return 0.0;
	vec3 q = p + vec3(wind.x, 0.0, wind.y) * time;
	q.xz += vec2(wind.x, wind.y) * hf * 18.0;   // 上ほど少し風下へ（雲の頭が傾く）
	float big = textureLod(big3, q / 2600.0, 0.0).r;
	float cn = clamp((w.r - 0.12) / 0.8, 0.0, 1.0);
	// ドームの高さ（0〜1）：中心は 1、縁へ向かって丸く下がる
	float h_top = dome_top(cn) * (0.85 + 0.25 * big);
	float dome = h_top - hf;
	if (dome < -0.3) return 0.0;
	// 大きなこぶ（積み重なった塔）と中くらいのこぶ：表面を外へ押し出す
	vec3 wq = q + (vec3(big, textureLod(big3, q.zxy / 2600.0 + 0.5, 0.0).r, big) - 0.5) * 260.0;
	float b1 = textureLod(noise3, wq / 1300.0, 0.0).r;
	float b2 = textureLod(noise3, wq / 520.0 + 0.27, 0.0).r;
	float bump = (b1 - 0.5) * 0.7 + (b2 - 0.5) * 0.3;
	// 底の近くはこぶを弱く（底は平ら）
	bump *= mix(0.45 + 0.55 * smoothstep(0.0, 0.3, hf), 0.4 + 0.9 * smoothstep(0.05, 0.6, hf), tower);   // 頭ほどもくもくを強く（カリフラワー）
	float sd = dome + bump;   // 表面からの距離のようなもの（正が内側）
	if (lod < 1.0 && sd > -0.06 && sd < 0.12) {
		vec3 dq = wq / 170.0 + vec3(0.0, -time * 0.003, 0.0);
		float fine = textureLod(detail3, dq, 0.0).r;
		sd += (fine - 0.55) * 0.07 * (1.0 - lod);
	}
	// 表面から内側へ約 40 m で濃さが上がりきる（雲の大きさによらずくっきり）
	float dens = smoothstep(0.0, 40.0, sd * top) * smoothstep(0.0, 0.03, hf);
	return dens;
}

float hg(float c, float g) {
	float g2 = g * g;
	return (1.0 - g2) / (12.566 * pow(max(1.0 + g2 - 2.0 * g * c, 1e-3), 1.5));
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
		float jit = ign(FRAGCOORD.xy + fract(TIME) * 37.0);
		float t = t0 + clamp(t0 * 0.008, 12.0, 220.0) * jit;
		float cos_t = dot(dir, sun_dir);
		// 位相関数：強い前方の山（逆光の銀の縁）＋ゆるい前方＋後方（太陽を背にした時の明るさ）
		float ph0 = min(hg(cos_t, 0.82), 1.2) * 0.45 + hg(cos_t, 0.35) * 0.35 + hg(cos_t, -0.25) * 0.20;
		float ph1 = hg(cos_t, 0.4) * 0.6 + 0.0796 * 0.4;
		float ph2 = 0.0796;
		// 太陽の色：低い太陽では雲の上側ほど金色に、下側は青い影に
		vec3 gold = mix(vec3(1.0), vec3(1.25, 0.92, 0.62), golden);
		vec3 trans_acc = vec3(0.0);
		float tw = 0.0;
		for (int i = 0; i < 200; i++) {
			if (i >= steps || t > t1 || T < 0.015) break;
			float dt = clamp(t * 0.008, 12.0, 220.0);
			vec3 p = cam + dir * t;
			vec4 w = wx(p.xz);
			if (w.r > 0.02) {
				float lod = smoothstep(9000.0, 22000.0, t);
				float rho = density(p, w, lod, TIME);
				if (rho > 0.001) {
					// 太陽の方向に 6 回、だんだん大股で調べて雲の中の影（光の通り道の濃さ）を積む
					float od = 0.0;
					float ls = 18.0 + 14.0 * jit;
					float lpos = 0.0;
					for (int k = 0; k < 6; k++) {
						lpos += ls;
						vec3 lp = p + sun_dir * lpos;
						od += density(lp, wx(lp.xz), max(lod, k > 0 ? 1.0 : 0.0), TIME) * ls;
						ls *= 1.8;
					}
					od *= sigma;
					float hf = clamp((p.y - w.b * 4000.0) / (w.g * 3000.0 + 1.0), 0.0, 1.0);
					// 多重散乱の近似：消散を 1, 0.3, 0.09 倍にした 3 段（深い所まで光が回り込む）
					float s0 = exp(-od);
					float s1 = exp(-od * 0.3);
					float s2 = exp(-od * 0.09);
					// 粉っぽさ（雲の表面のすぐ内側は暗い）：太陽を背にしたときに効く
					// 表面のすぐ内側（太陽側への道のりが短く、まだ光が散らばり切っていない所）は少し暗い。
					// 正面から光が当たる時もこぶの輪郭が見えるように少しだけ効かせる
					float powder = 1.0 - exp(-od * 1.6);
					powder = mix(1.0, 0.3 + 0.7 * powder, 0.3 + 0.35 * (0.5 - 0.5 * cos_t));
					vec3 sun_s = sun_col * mix(vec3(1.0), gold, smoothstep(0.2, 0.9, hf)) * (s0 * ph0 + s1 * ph1 * 0.6 + s2 * ph2 * 0.2) * 12.566 * 0.85 * powder;
					// 空の光の遮られ方：雲の中で上に残っている厚さ（ドームの形から滑らかに見積もる）で暗くする
					float cn = clamp((w.r - 0.12) / 0.8, 0.0, 1.0);
					float above = max(dome_top(cn) - hf, 0.0) * (w.g * 3000.0);
					float sky_vis = mix(0.3, 1.0, exp(-above * 0.004));
					vec3 sky = mix(amb_bot, amb_top, 0.25 + 0.75 * hf) * sky_vis;
					// 厚い雲の下の方は、太陽の光が雲の中を長く通ってくるので暗い（光の調べる距離 約 750 m を超える分の補い）
					sun_s *= mix(1.0, mix(0.5, 1.0, smoothstep(0.0, 0.45, hf)), smoothstep(0.3, 0.8, cn));
					vec3 bounce = ground_col * (1.0 - hf) * (1.0 - hf) * 0.6;
					vec3 S = sun_s + sky + bounce;
					float ext = rho * sigma;
					float a = 1.0 - exp(-ext * dt);
					// 1 歩ぶんの不透明度 a で前から順に重ねる
					col += T * S * a;
					trans_acc += T * a * vec3(t);
					tw += T * a;
					T *= 1.0 - a;
				}
			} else {
				t += dt;   // 雲の無い所は大股で
			}
			t += dt;
		}
		// 遠い雲は霞に溶かす（雲の重心の距離で 1 回だけ）
		if (tw > 0.0) {
			float tm = trans_acc.x / tw;
			float f = 1.0 - exp(-fog_density * tm * 1.1);
			col = mix(col, fog_col * (1.0 - T), f);
		}
	}
	ALBEDO = col;
	ALPHA = 1.0 - T;
}
