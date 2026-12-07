// 遠景：土地被覆（ESA WorldCover の分類コード）を色に置き換える。色は同梱の航空写真で測った平均色（landcover.json）。
shader_type spatial;
render_mode diffuse_burley, specular_disabled;

uniform sampler2D lc_mid : filter_nearest, repeat_disable;   // 約 50 km 四方
uniform sampler2D lc_far : filter_nearest, repeat_disable;   // 約 300 km 四方
// 色は線形（スクリプト側で sRGB から変換して渡す。描画方式によって source_color の扱いが違うため）
uniform vec2 lc_half = vec2(25000.0, 150000.0);
uniform vec3 c10 = vec3(0.0481, 0.0646, 0.0344);  // 樹林
uniform vec3 c20 = vec3(0.1619, 0.1444, 0.0846);  // 低木
uniform vec3 c30 = vec3(0.2459, 0.2122, 0.1385);  // 草地
uniform vec3 c40 = vec3(0.2013, 0.1682, 0.1072);  // 農地
uniform vec3 c50 = vec3(0.2459, 0.2234, 0.2159);  // 市街地
uniform vec3 c60 = vec3(0.3510, 0.3047, 0.2622);  // 裸地
uniform vec3 c80 = vec3(0.0481, 0.0615, 0.0846);  // 水面
uniform vec3 c90 = vec3(0.1385, 0.1385, 0.0975);  // 湿地

varying vec3 world_pos;
// 最遠景（土地被覆の外側、±400 km）：標高から色を決める（海・平地・山の森・高い山の雪）
uniform float outer_on = 0.0;
uniform float snow_line = 2300.0;
// 雲の影（clouds.gd の影マップ。1 = 雲の影の中）
uniform sampler2D cloud_shadow : filter_linear, repeat_disable;
uniform vec3 cloud_rect = vec3(-30000.0, -30000.0, 0.0);   // x, z の左上と 1/幅
uniform float cloud_shadow_on = 0.0;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec3 class_color(float v) {
	int c = int(round(v * 255.0));
	if (c == 10) return c10;
	if (c == 20) return c20;
	if (c == 30) return c30;
	if (c == 40) return c40;
	if (c == 50) return c50;
	if (c == 60) return c60;
	if (c == 70) return vec3(0.85);
	if (c == 80) return c80;
	if (c == 90 || c == 95) return c90;
	return c40;
}

// 約 50 km 四方の航空写真（メニューから取得したとき）。霞の補正と色の調整は ground.gdshader と同じ
uniform sampler2D mid_photo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 mid_rect = vec3(-25000.0, -25000.0, 0.00002);
uniform float mid_on = 0.0;
uniform float mid_gain = 0.88;   // 遠くの写真は霞の分だけ近くより暗めに見える方が自然
uniform vec3 photo_lo = vec3(0.0);
uniform vec3 photo_hi = vec3(1.0);
uniform vec3 photo_grade = vec3(1.08, 1.0, 1.0);

// 近景の航空写真（photo_grade・霞の補正後）と明るさをそろえる倍率
uniform float grade = 1.6;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

// 分類の格子がそのまま四角く見えないよう、隣り合う 4 マスの色をなめらかに混ぜ、境目を雑音でゆがめる
vec3 lc_color(sampler2D t, vec2 uv, vec2 p, float cell) {
	vec2 sz = vec2(textureSize(t, 0));
	vec2 warp = vec2(vnoise(p / (cell * 1.7)), vnoise(p / (cell * 1.7) + 17.3)) - 0.5;
	vec2 f = uv * sz - 0.5 + warp * 1.4;
	vec2 i = floor(f);
	vec2 w = smoothstep(0.15, 0.85, fract(f));
	ivec2 mx = ivec2(sz) - 1;
	vec3 a = class_color(texelFetch(t, clamp(ivec2(i), ivec2(0), mx), 0).r);
	vec3 b = class_color(texelFetch(t, clamp(ivec2(i) + ivec2(1, 0), ivec2(0), mx), 0).r);
	vec3 c = class_color(texelFetch(t, clamp(ivec2(i) + ivec2(0, 1), ivec2(0), mx), 0).r);
	vec3 d = class_color(texelFetch(t, clamp(ivec2(i) + ivec2(1, 1), ivec2(0), mx), 0).r);
	return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
}

void fragment() {
	vec2 p = world_pos.xz;
	vec3 col;
	if (abs(p.x) < lc_half.x && abs(p.y) < lc_half.x) {
		vec2 sz = vec2(textureSize(lc_mid, 0));
		col = lc_color(lc_mid, (p + lc_half.x) / (2.0 * lc_half.x), p, 2.0 * lc_half.x / sz.x);
	} else {
		vec2 sz = vec2(textureSize(lc_far, 0));
		col = lc_color(lc_far, (p + lc_half.y) / (2.0 * lc_half.y), p, 2.0 * lc_half.y / sz.x);
	}
	if (outer_on > 0.5) {
		float edge = lc_half.y - max(abs(p.x), abs(p.y));
		if (edge < 8000.0) {
			// 地球の丸みで下げた分を戻して海抜に
			float elev = world_pos.y + dot(p, p) / (2.0 * 6371000.0);
			float n = vnoise(p / 6000.0) * 0.6 + vnoise(p / 1700.0) * 0.4;
			vec3 land = mix(c40, mix(c50, c40, 0.6), smoothstep(0.55, 0.75, n));
			land = mix(land, mix(c10, c30, 0.25 * n), smoothstep(60.0, 450.0, elev + (n - 0.5) * 300.0));
			land = mix(land, vec3(0.50, 0.52, 0.56), smoothstep(snow_line - 250.0, snow_line + 250.0, elev + (n - 0.5) * 500.0));
			vec3 oc = mix(land, c80, 1.0 - smoothstep(1.0, 6.0, elev));
			col = mix(oc, col, smoothstep(0.0, 8000.0, edge));
		}
	}
	// 畑や家並みの細かなまだら（遠くほど目立たない）
	col *= 0.88 + 0.24 * vnoise(p / 90.0) * (1.0 - smoothstep(4000.0, 20000.0, length(CAMERA_POSITION_WORLD - world_pos)));
	col *= grade;
	if (mid_on > 0.5) {
		vec2 uv = (p - mid_rect.xy) * mid_rect.z;
		vec2 e = min(uv, 1.0 - uv);
		float f = smoothstep(0.0, 0.06, min(e.x, e.y));   // 外周 3 km で土地被覆の色へつなぐ
		if (f > 0.0) {
			vec3 c = clamp((texture(mid_photo, uv).rgb - photo_lo) / max(photo_hi - photo_lo, vec3(0.01)), 0.0, 1.0);
			c = mix(vec3(dot(c, vec3(0.299, 0.587, 0.114))), c, photo_grade.x);
			c = max(((c - 0.18) * photo_grade.y + 0.18) * photo_grade.z, 0.0);
			col = mix(col, c * mid_gain, f);
		}
	}
	float cs = cloud_shadow_on * texture(cloud_shadow, (world_pos.xz - cloud_rect.xy) * cloud_rect.z).r;
	ALBEDO = col * (1.0 - 0.38 * cs);
	ROUGHNESS = 1.0;
}
