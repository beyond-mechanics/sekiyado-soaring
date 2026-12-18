// 地面：航空写真に、近くだけ草地のざらつきを足す。
shader_type spatial;
render_mode diffuse_burley, specular_disabled;

uniform sampler2D photo : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
uniform float grain_scale = 0.03;      // 1 / 模様の大きさ [1/m]
uniform float grain_strength = 0.04;
// 写真の調子（Electron 版の photoGrade：彩度・コントラスト・明るさ）。Compatibility は明るい所が飛びやすいのでコントラストを抑える
uniform vec3 photo_grade = vec3(1.08, 1.0, 1.0);
// 写真の明暗から作る浅い凹凸（林・生け垣・家並みが少し盛り上がって見え、太陽の向きで陰影が付く）。中距離だけ
uniform float relief = 1.0;
// 高解像度写真の霞の除去（チャンネルごとのレベル補正、線形）
uniform vec3 photo_lo = vec3(0.0);
uniform vec3 photo_hi = vec3(1.0);
uniform vec2 photo_texel = vec2(0.000122, 0.000122);
// 写真のくっきりさ（ぼかした写真との差を足すアンシャープマスク。空撮らしい精細さ）
uniform float sharpen = 0.0;
// 太陽の低さ（0＝高い、1＝地平線近く）。低いほど凹凸の陰影を強くし、林の木々の丸みも出す
uniform float sun_low = 0.0;
// 赤紫の色かぶりを引く強さ（0＝そのまま）
uniform float magenta_cut = 0.8;

varying vec3 world_pos;
// 森の立体化（視差による樹冠の盛り上がり＋太陽側の樹冠が落とす影）。画質「高」以上。0 で無し
uniform int forest_steps = 0;
uniform float forest_height = 12.0;          // 樹冠の高さ [m]（景観の 3D の木 13〜17 m より少し低く、木が上に抜ける）
uniform vec2 uv_per_m = vec2(0.0005);        // 写真の UV / m
uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);  // 太陽への向き（main.gd の _apply_golden）
uniform sampler2D lc_mid : filter_nearest, repeat_disable;   // 土地被覆（ESA WorldCover、10＝樹林）。夏の田の濃い緑を林と間違えないための門番
uniform float lc_half = 25000.0;
uniform float lc_on = 0.0;

// 写真から「樹冠の高さ」（土地被覆が樹林の所だけで使う）：暗い所（樹冠とその陰）ほど高く、明るい所（林の中の空き地・道）は低い。
// 冬の写真では落葉樹林が緑でないので、色は青っぽい所（水・影の青）を除くだけ
float photo_tree(vec2 uv) {
	vec3 p = texture(photo, uv, 1.0).rgb;
	float l = dot(p, vec3(0.299, 0.587, 0.114));
	return smoothstep(0.34, 0.14, l) * smoothstep(-0.04, 0.0, p.g - p.b);
}

// 土地被覆で樹林の所（24 m 格子を 4 点で補間し、縁を少し広げる）
float lc_forest(vec2 p) {
	if (lc_on < 0.5) return 1.0;
	vec2 sz = vec2(textureSize(lc_mid, 0));
	vec2 f = (p + lc_half) / (2.0 * lc_half) * sz - 0.5;
	ivec2 i = ivec2(floor(f));
	vec2 t = fract(f);
	float a = float(int(round(texelFetch(lc_mid, i, 0).r * 255.0)) == 10);
	float b = float(int(round(texelFetch(lc_mid, i + ivec2(1, 0), 0).r * 255.0)) == 10);
	float c = float(int(round(texelFetch(lc_mid, i + ivec2(0, 1), 0).r * 255.0)) == 10);
	float d = float(int(round(texelFetch(lc_mid, i + ivec2(1, 1), 0).r * 255.0)) == 10);
	return smoothstep(0.05, 0.5, mix(mix(a, b, t.x), mix(c, d, t.x), t.y));
}
#include "city_lights.gdshaderinc"
// 雲の影（clouds.gd の影マップ。1 = 雲の影の中）
uniform sampler2D cloud_shadow : filter_linear, repeat_disable;
uniform vec3 cloud_rect = vec3(-30000.0, -30000.0, 0.0);   // x, z の左上と 1/幅
uniform float cloud_shadow_on = 0.0;

// 近くの質感（terrain.gd の _load_ground_detail）
uniform float pbr_on = 0.0;
uniform sampler2D pbr_grass : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pbr_soil : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pbr_asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pbr_dry : source_color, filter_linear_mipmap_anisotropic, repeat_enable;   // 枯れ草（冬の土手・草地）。凹凸は芝のものを使う（サンプラーの数を増やさない）
uniform float pbr_dry_on = 0.0;
uniform sampler2D pbr_grass_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pbr_soil_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pbr_asphalt_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pbr_mask : filter_linear_mipmap, repeat_disable;   // R＝舗装、G＝土、B＝芝
uniform vec4 pbr_mask_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform float pbr_mask_on = 0.0;
// 滑走路の芝刈りの縞：x, y = 滑走路の向きの sin, cos、z, w = 縞を付ける範囲の半分の長さ・幅 [m]
uniform vec4 mow_rwy = vec4(0.0, 1.0, 0.0, 0.0);
uniform float mow_on = 0.0;

// 素材の色を平均色で割って「明るさ・色のゆらぎ」だけにする。
// 平均色はいちばん小さいミップマップから取る（描画方式によって sRGB の扱いが違っても、サンプルと同じ色空間になる）
vec3 pbr_detail(sampler2D t, vec2 uv) {
	vec3 avg = textureLod(t, vec2(0.5), 12.0).rgb;
	vec3 r = texture(t, uv).rgb / (avg + 1e-3);
	return mix(vec3(dot(r, vec3(0.299, 0.587, 0.114))), r, 0.1);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 puv = UV;
	float dist0 = length(world_pos - CAMERA_POSITION_WORLD);
	float canopy_shade = 1.0;
	float canopy_side = 0.0;
	vec2 canopy_grad = vec2(0.0);
	if (forest_steps > 0) {
		float ff = smoothstep(40.0, 160.0, dist0) * (1.0 - smoothstep(2200.0, 3500.0, dist0));
		float gate = ff > 0.001 ? lc_forest(world_pos.xz) : 0.0;
		if (gate > 0.001) {
			float H = forest_height * ff * gate;
			vec3 V = normalize(CAMERA_POSITION_WORLD - world_pos);
			// 視線が樹冠の高さ H にある所から地面（この画素）まで、視線をたどって樹冠に当たる所を探す
			vec2 span = V.xz / max(V.y, 0.08) * H * uv_per_m;
			int n = forest_steps;
			float dh = 1.0 / float(n);
			vec2 p = UV + span;
			float ray = 1.0;
			float prev_t = photo_tree(p);
			float hit_t = 0.0;
			for (int i = 0; i < n; i++) {
				float t = photo_tree(p);
				if (t >= ray) { hit_t = t; break; }
				p -= span * dh;
				ray -= dh;
				prev_t = t;
			}
			puv = p;
			// 樹冠の上か、樹冠の横（林の縁の壁）か：当たった高さが樹冠の頂より低いほど横
			canopy_side = clamp((hit_t - ray) * 3.0, 0.0, 1.0) * step(0.05, hit_t);
			// 樹冠の丸み（林らしさの傾きを法線に）
			float tx = photo_tree(p + vec2(photo_texel.x * 3.0, 0.0));
			float tz = photo_tree(p + vec2(0.0, photo_texel.y * 3.0));
			canopy_grad = vec2(hit_t - tx, hit_t - tz) * 1.6 * ff;
			// 太陽側の樹冠が落とす影：当たった所から太陽へ向かってたどる
			if (sun_dir.y > 0.02) {
				vec3 L = normalize(sun_dir);
				float h0 = max(ray, 0.0);
				vec2 sspan = L.xz / max(L.y, 0.06) * H * uv_per_m;
				float sh = 0.0;
				for (int k = 1; k <= 6; k++) {
					float fk = float(k) / 6.0;
					float rh = h0 + fk * (1.0 - h0);
					float t = photo_tree(p + sspan * fk * (1.0 - h0));
					sh = max(sh, smoothstep(rh, rh + 0.15, t));
				}
				canopy_shade = 1.0 - 0.55 * sh * ff * gate;
			}
		}
	}
	vec3 c = clamp((texture(photo, puv).rgb - photo_lo) / max(photo_hi - photo_lo, vec3(0.01)), 0.0, 1.0);
	float dist = length(world_pos - CAMERA_POSITION_WORLD);
	if (sharpen > 0.0) {
		// 2 段ぼかした写真との差（細かい模様だけ）を足す。遠くはミップが粗くなるので自然に弱まる
		vec3 blur = clamp((texture(photo, puv, 2.0).rgb - photo_lo) / max(photo_hi - photo_lo, vec3(0.01)), 0.0, 1.0);
		vec3 hp = clamp(c - blur, vec3(-0.12), vec3(0.12));
		c = max(c + hp * sharpen * (1.0 - smoothstep(4000.0, 12000.0, dist)), 0.0);
	}
	float fade = 1.0 - smoothstep(60.0, 500.0, dist);
	float g = texture(grain, world_pos.xz * grain_scale).r * 0.6 + texture(grain, world_pos.xz * grain_scale * 4.1).r * 0.4;
	float pf = pbr_on * (1.0 - smoothstep(25.0, 700.0, dist));
	if (pf > 0.001) {
		vec2 p = world_pos.xz;
		vec4 mk = pbr_mask_on > 0.5 ? texture(pbr_mask, (p - pbr_mask_rect.xy) * pbr_mask_rect.zw) : vec4(0.0);
		float green = smoothstep(0.0, 0.05, c.g - max(c.r, c.b) * 0.92);
		float wA = clamp(mk.r * 1.2, 0.0, 1.0);
		float wG = (1.0 - wA) * clamp(max(mk.b, green) - mk.g * 0.6, 0.0, 1.0);
		float wS = max(0.0, 1.0 - wA - wG);
		// 草地のうち、写真が緑でない所（冬の芝・土手の枯れ草）は枯れ草の素材
		float wD = pbr_dry_on * wG * (1.0 - green);
		wG -= wD;
		// 近く（〜60 m）は細かい模様を強く、3 段のスケールを重ねて繰り返しを目立たなくする
		float near_k = 1.0 - smoothstep(15.0, 90.0, dist);
		vec3 det = pbr_detail(pbr_grass, p / 2.2) * wG
			+ pbr_detail(pbr_soil, p / 2.6) * wS
			+ pbr_detail(pbr_asphalt, p / 5.5) * wA
			+ (pbr_dry_on > 0.5 ? pbr_detail(pbr_dry, p / 2.4) * wD : vec3(wD));
		vec3 det2 = pbr_detail(pbr_grass, p / 17.0) * wG + pbr_detail(pbr_soil, p / 19.0) * wS + vec3(wA)
			+ (pbr_dry_on > 0.5 ? pbr_detail(pbr_dry, p / 21.0) * wD : vec3(wD));
		vec3 det3 = pbr_detail(pbr_grass, p * vec2(0.0161, 0.0187) + 0.37) * (wG + wD) + vec3(wS + wA);
		c *= mix(vec3(1.0), det * mix(vec3(1.0), det2, 0.5) * mix(vec3(1.0), det3, 0.35), pf * mix(0.6, 0.85, near_k));
		if (mow_on > 0.5) {
			// 芝刈り機の往復で、刈った向きの違う帯（幅 約 2.4 m）が明るい・暗いを繰り返す。
			// 帯は少し蛇行し、帯の明暗の強さも場所でむらがある。縞が画素より細くなる遠くでは消す（ちらつかない）
			float along = p.x * mow_rwy.x - p.y * mow_rwy.y;
			float cross = p.x * mow_rwy.y + p.y * mow_rwy.x;
			float inside = (1.0 - smoothstep(mow_rwy.z - 40.0, mow_rwy.z, abs(along))) * (1.0 - smoothstep(mow_rwy.w - 8.0, mow_rwy.w, abs(cross)));
			if (inside > 0.001) {
				float wob = (texture(grain, vec2(along * 0.004, cross * 0.01)).r - 0.5) * 1.6;
				float u = (cross + wob) / 2.4;
				float aa = fwidth(u);
				float band = smoothstep(-0.4 - aa, 0.4 + aa, sin(u * 3.14159) * 0.5) * 2.0 - 1.0;
				band *= 1.0 - smoothstep(0.25, 0.6, aa);
				float vary = 0.6 + 0.8 * texture(grain, vec2(along, cross) * 0.006).r;
				float k = band * vary * inside * (wG + wD) * pf;
				c *= 1.0 + vec3(0.06, 0.05, 0.02) * k;
			}
		}
		float lum = dot(c, vec3(0.299, 0.587, 0.114));
		c = max(mix(vec3(lum), c, 1.0 + 0.3 * wG * pf), 0.0);
		// 凹凸：接線空間の xy を世界の x・z の傾きとして足す（地面はほぼ水平）
		vec2 n2 = (texture(pbr_grass_n, p / 2.2).xy * 2.0 - 1.0) * (wG + wD)
			+ (texture(pbr_soil_n, p / 2.6).xy * 2.0 - 1.0) * wS
			+ (texture(pbr_asphalt_n, p / 5.5).xy * 2.0 - 1.0) * wA;
		vec3 wp = vec3(n2.x, 0.0, -n2.y) * (0.45 * pf);
		NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(wp, 0.0)).xyz);
	} else {
		c *= 1.0 + (g - 0.5) * 2.0 * grain_strength * fade;
	}
	// 冬の写真の赤紫の色かぶり（家並み・田の土が紫っぽく見える）：赤と青が両方とも緑より強い分だけ引く。
	// 赤い屋根（青が弱い）・青い屋根（赤が弱い）はほとんど変わらない
	float magenta = max(min(c.r, c.b) - c.g, 0.0);
	c.rb -= magenta * magenta_cut;
	c.g += magenta * magenta_cut * 0.15;
	// 遠くの写真（冬の家並み）の赤紫がかった色みを遠景と同じように少し緑寄りに
	c *= mix(vec3(1.0), vec3(0.96, 1.03, 0.88), smoothstep(800.0, 4000.0, dist));
	c = mix(vec3(dot(c, vec3(0.299, 0.587, 0.114))), c, photo_grade.x);
	c = max(((c - 0.18) * photo_grade.y + 0.18) * photo_grade.z, 0.0);
	if (relief > 0.0) {
		// 太陽が低いほど強く・遠くまで（夕方の空撮のような陰影）
		float rk = 1.0 + 0.7 * sun_low;
		// 近く（数百 m 以内）では写真の明暗のむら（枯れ草・土の濃淡）が起伏に見えて、低い太陽で迷彩のようなまだらになるので効かせない
		float rf = relief * smoothstep(200.0, 900.0, dist) * (1.0 - smoothstep(3000.0 + 5000.0 * sun_low, 7000.0 + 7000.0 * sun_low, dist));
		if (rf > 0.001) {
			vec3 lw = vec3(0.299, 0.587, 0.114);
			float l0 = dot(texture(photo, puv).rgb, lw);
			float lx = dot(texture(photo, puv + vec2(photo_texel.x * 2.0, 0.0)).rgb, lw);
			float lz = dot(texture(photo, puv + vec2(0.0, photo_texel.y * 2.0)).rgb, lw);
			// 暗い所（林・影）を高いとみなす：明るさの傾きを法線の傾きに
			vec2 grad = vec2(l0 - lx, l0 - lz) * 4.0 * rf * rk;
			// 林（暗い緑）は木の一本一本の丸み：細かいノイズで法線を揺らす
			float tree = smoothstep(0.30, 0.18, l0) * smoothstep(-0.01, 0.03, c.g - c.b);
			if (tree > 0.01) {
				vec2 q = world_pos.xz / 60.0;   // 模様の大きさ 約 6 m（木の樹冠）
				float n0 = texture(grain, q).r;
				vec2 tg = vec2(n0 - texture(grain, q + vec2(0.01, 0.0)).r, n0 - texture(grain, q + vec2(0.0, 0.01)).r);
				grad += tg * 2.5 * tree * rf * rk * (1.0 - smoothstep(800.0, 2500.0, dist));
			}
			// 傾きの上限：明暗の差が大きい所でも斜面は 20° ほどまで（真っ黒な影の斑点にならない）
			grad /= max(1.0, length(grad) / 0.36);
			vec3 wn = normalize(vec3(-grad.x, 1.0, -grad.y));
			NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(wn - vec3(0.0, 1.0, 0.0), 0.0)).xyz);
		}
	}
	if (forest_steps > 0 && (canopy_side > 0.0 || canopy_grad != vec2(0.0))) {
		// 林の縁の壁は暗く（幹と林の中の陰）、樹冠の丸みで陰影
		c *= 1.0 - 0.45 * canopy_side;
		vec3 wn = normalize(vec3(-canopy_grad.x, 1.0, -canopy_grad.y));
		NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(wn - vec3(0.0, 1.0, 0.0), 0.0)).xyz);
	}
	c *= canopy_shade;
	float cs = cloud_shadow_on * texture(cloud_shadow, (world_pos.xz - cloud_rect.xy) * cloud_rect.z).r;
	ALBEDO = c * (1.0 - 0.38 * cs);
	ROUGHNESS = 0.95;
	if (city_night > 0.002 && lc_on > 0.5) {
		EMISSION = city_lights(world_pos.xz, cl_built(lc_mid, (world_pos.xz + lc_half) / (2.0 * lc_half)));
	}
}
