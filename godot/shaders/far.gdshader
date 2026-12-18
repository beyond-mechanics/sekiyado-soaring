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
#include "city_lights.gdshaderinc"
// 最遠景（土地被覆の外側、±400 km）：標高から色を決める（海・平地・山の森・高い山の雪）
uniform float outer_on = 0.0;
// 遠くの水面（霞ヶ浦・東京湾・太平洋・川）：空を映し、太陽の方向はきらめく
uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);
uniform vec3 sun_col = vec3(1.0);
uniform vec3 sky_top = vec3(0.06, 0.18, 0.5);
uniform vec3 sky_horizon = vec3(0.45, 0.55, 0.66);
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

// 関東一円と富士山の航空写真（約 31 m/画素、32 km 四方のタイルごとに 1 層。kanto_terrain.gd・tools/fetch_kanto.py）
uniform sampler2DArray kanto_photo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 kanto_grid = vec4(-128000.0, -128000.0, 0.00003125, 0.0);   // 左上 x, z、1/タイルの幅
uniform vec2 kanto_dim = vec2(7.0, 8.0);                                 // タイルの列数・行数
uniform float kanto_on = 0.0;
uniform float kanto_gain = 0.88;

// 機体の周りの高解像度の航空写真（約 4 m/画素、photo_stream.gd が飛行中に取得）。1 km 四方の区画が 1 層、
// 区画 (ix, iz) は層 (ix mod K) + (iz mod K)·K。stream_keys はその層に今入っている区画の (ix, iz)
uniform sampler2DArray stream_photo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D stream_keys : filter_nearest, repeat_disable;
uniform vec4 stream_info = vec4(1024.0, 0.0009765625, 16.0, 0.0);   // 区画の幅、1/幅、K
uniform float stream_on = 0.0;
// 2 段目（機体のすぐ周り、ズーム 16・512 m 区画＝約 2 m/画素）
uniform sampler2DArray stream2_photo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D stream2_keys : filter_nearest, repeat_disable;
uniform vec4 stream2_info = vec4(512.0, 0.001953125, 8.0, 0.0);
uniform float stream2_on = 0.0;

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
// 水域（分類 80）の割合を、隣り合う 4 マスでなめらかに
float lc_water(sampler2D t, vec2 uv) {
	vec2 sz = vec2(textureSize(t, 0));
	vec2 f = uv * sz - 0.5;
	vec2 i = floor(f);
	vec2 w = smoothstep(0.2, 0.8, fract(f));
	ivec2 mx = ivec2(sz) - 1;
	float a = float(int(round(texelFetch(t, clamp(ivec2(i), ivec2(0), mx), 0).r * 255.0)) == 80);
	float b = float(int(round(texelFetch(t, clamp(ivec2(i) + ivec2(1, 0), ivec2(0), mx), 0).r * 255.0)) == 80);
	float c = float(int(round(texelFetch(t, clamp(ivec2(i) + ivec2(0, 1), ivec2(0), mx), 0).r * 255.0)) == 80);
	float d = float(int(round(texelFetch(t, clamp(ivec2(i) + ivec2(1, 1), ivec2(0), mx), 0).r * 255.0)) == 80);
	return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
}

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

// 飛行中に取得した写真（photo_stream.gd）を重ねる。区画が今の層に入っていなければ col のまま
vec3 stream_layer(sampler2DArray ph, sampler2D keys, vec4 info, vec2 p, vec3 col, vec3 kanto_low, vec2 cam) {
	vec2 g = p * info.y;
	vec2 sc = floor(g);
	float K = info.z;
	vec2 slot = mod(sc, K);
	vec2 key = texelFetch(keys, ivec2(slot), 0).rg;
	if (abs(key.x - sc.x) > 0.5 || abs(key.y - sc.y) > 0.5) {
		return col;
	}
	vec3 suv = vec3(g - sc, slot.y * K + slot.x);
	vec3 c = textureGrad(ph, suv, dFdx(g), dFdy(g)).rgb;
	if (kanto_low.r >= 0.0) {
		// 撮影時期の違う写真がつぎはぎに見えないよう、大まかな色は関東の写真（霞の補正済み）に合わせる（約 500〜700 m のぼかし同士で比べる）
		vec3 sl = textureLod(ph, suv, info.x > 800.0 ? 6.5 : 5.5).rgb;
		c *= clamp((kanto_low + 0.02) / (sl + 0.02), vec3(0.5), vec3(2.0));
	}
	c = mix(vec3(dot(c, vec3(0.299, 0.587, 0.114))), c, photo_grade.x);
	c = max(((c - 0.18) * photo_grade.y + 0.18) * photo_grade.z, 0.0);
	// 取得している範囲（機体の周り K 区画）の外周 1.5 区画で、外側の写真へなめらかに移る
	vec2 d = abs(p - cam) * info.y;
	float f = 1.0 - smoothstep(K * 0.5 - 2.0, K * 0.5 - 0.5, max(d.x, d.y));
	return mix(col, c * kanto_gain, f);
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
	// 冬の写真・分類色の赤紫がかった色みを、近くの写真に合わせて少し緑寄りに
	col *= vec3(0.96, 1.03, 0.86);
	vec3 kanto_low = vec3(-1.0);   // 関東の写真を約 700 m にぼかした色（50 km 四方の写真の色合わせに使う）
	if (kanto_on > 0.5) {
		vec2 g = (p - kanto_grid.xy) * kanto_grid.z;
		if (g.x > 0.0 && g.y > 0.0 && g.x < kanto_dim.x && g.y < kanto_dim.y) {
			vec2 cell = floor(g);
			vec3 kuv = vec3(g - cell, cell.y * kanto_dim.x + cell.x);
			// タイルの境目でミップマップの段がとばないよう、微分は連続な g から渡す
			vec3 c = textureGrad(kanto_photo, kuv, dFdx(g), dFdy(g)).rgb;
			kanto_low = textureLod(kanto_photo, kuv, 4.5).rgb;
			c = mix(vec3(dot(c, vec3(0.299, 0.587, 0.114))), c, photo_grade.x);
			c = max(((c - 0.18) * photo_grade.y + 0.18) * photo_grade.z, 0.0);
			float edge = min(min(g.x, kanto_dim.x - g.x), min(g.y, kanto_dim.y - g.y)) / kanto_grid.z;
			col = mix(col, c * kanto_gain, smoothstep(0.0, 4000.0, edge));   // 外周 4 km で土地被覆の色へつなぐ
		}
	}
	if (mid_on > 0.5) {
		vec2 uv = (p - mid_rect.xy) * mid_rect.z;
		vec2 e = min(uv, 1.0 - uv);
		float f = smoothstep(0.0, 0.06, min(e.x, e.y));   // 外周 3 km で土地被覆の色へつなぐ
		if (f > 0.0) {
			vec3 c = clamp((texture(mid_photo, uv).rgb - photo_lo) / max(photo_hi - photo_lo, vec3(0.01)), 0.0, 1.0);
			if (kanto_low.r >= 0.0) {
				// 50 km 四方の写真（冬の撮影で青紫がかる）の大まかな色を、関東の写真の同じ所の色に合わせる（細部は 50 km 四方の写真のまま）
				vec3 ml = clamp((textureLod(mid_photo, uv, 5.5).rgb - photo_lo) / max(photo_hi - photo_lo, vec3(0.01)), 0.0, 1.0);
				c *= clamp((kanto_low + 0.02) / (ml + 0.02), vec3(0.5), vec3(2.0));
			}
			c = mix(vec3(dot(c, vec3(0.299, 0.587, 0.114))), c, photo_grade.x);
			c = max(((c - 0.18) * photo_grade.y + 0.18) * photo_grade.z, 0.0);
			col = mix(col, c * mid_gain, f);
		}
	}
	if (stream_on > 0.5) {
		col = stream_layer(stream_photo, stream_keys, stream_info, p, col, kanto_low, CAMERA_POSITION_WORLD.xz);
	}
	if (stream2_on > 0.5) {
		col = stream_layer(stream2_photo, stream2_keys, stream2_info, p, col, kanto_low, CAMERA_POSITION_WORLD.xz);
	}
	// 水面：分類が水域の所（最遠景では海抜 0 m の所）に空の映り込みと太陽のきらめき
	float wf;
	if (abs(p.x) < lc_half.x && abs(p.y) < lc_half.x) {
		wf = lc_water(lc_mid, (p + lc_half.x) / (2.0 * lc_half.x));
	} else {
		wf = lc_water(lc_far, (p + lc_half.y) / (2.0 * lc_half.y));
	}
	if (outer_on > 0.5 && lc_half.y - max(abs(p.x), abs(p.y)) < 0.0) {
		wf = 1.0 - smoothstep(1.0, 6.0, world_pos.y + dot(p, p) / (2.0 * 6371000.0));
	}
	if (wf > 0.01) {
		vec3 v = normalize(CAMERA_POSITION_WORLD - world_pos);
		vec2 wn2 = (vec2(vnoise(p / 37.0 + TIME * 0.05), vnoise(p / 37.0 + 9.1 - TIME * 0.04)) - 0.5) * 0.06;
		vec3 wn = normalize(vec3(wn2.x, 1.0, wn2.y));
		vec3 r = reflect(-v, wn);
		float fres = 0.02 + 0.98 * pow(1.0 - clamp(dot(wn, v), 0.0, 1.0), 5.0);
		vec3 sky = mix(sky_horizon, sky_top, pow(clamp(r.y, 0.0, 1.0), 0.5));
		float rs = max(dot(r, sun_dir), 0.0);
		vec3 wc = col * (1.0 - fres) * 0.6 + sky * fres + sun_col * (pow(rs, 300.0) * 6.0 + pow(rs, 25.0) * 0.25);
		col = mix(col, wc, wf);
	}
	float cs = cloud_shadow_on * texture(cloud_shadow, (world_pos.xz - cloud_rect.xy) * cloud_rect.z).r;
	ALBEDO = col * (1.0 - 0.38 * cs);
	ROUGHNESS = 1.0;
	if (city_night > 0.002) {
		// 街の灯り（土地被覆が市街地の所）
		float built;
		if (abs(p.x) < lc_half.x && abs(p.y) < lc_half.x) {
			built = cl_built(lc_mid, (p + lc_half.x) / (2.0 * lc_half.x));
		} else if (abs(p.x) < lc_half.y && abs(p.y) < lc_half.y) {
			built = cl_built(lc_far, (p + lc_half.y) / (2.0 * lc_half.y));
		} else {
			built = 0.0;
		}
		EMISSION = city_lights(p, built * (1.0 - wf));
	}
}
