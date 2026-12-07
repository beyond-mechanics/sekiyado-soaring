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

varying vec3 world_pos;
// 雲の影（clouds.gd の影マップ。1 = 雲の影の中）
uniform sampler2D cloud_shadow : filter_linear, repeat_disable;
uniform vec3 cloud_rect = vec3(-30000.0, -30000.0, 0.0);   // x, z の左上と 1/幅
uniform float cloud_shadow_on = 0.0;

// 近くの質感（terrain.gd の _load_ground_detail）
uniform float pbr_on = 0.0;
uniform sampler2D pbr_grass : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pbr_soil : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pbr_asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pbr_grass_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pbr_soil_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pbr_asphalt_n : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pbr_mask : filter_linear_mipmap, repeat_disable;   // R＝舗装、G＝土、B＝芝
uniform vec4 pbr_mask_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform float pbr_mask_on = 0.0;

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
	vec3 c = clamp((texture(photo, UV).rgb - photo_lo) / max(photo_hi - photo_lo, vec3(0.01)), 0.0, 1.0);
	float dist = length(world_pos - CAMERA_POSITION_WORLD);
	if (sharpen > 0.0) {
		// 2 段ぼかした写真との差（細かい模様だけ）を足す。遠くはミップが粗くなるので自然に弱まる
		vec3 blur = clamp((texture(photo, UV, 2.0).rgb - photo_lo) / max(photo_hi - photo_lo, vec3(0.01)), 0.0, 1.0);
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
		vec3 det = pbr_detail(pbr_grass, p / 3.0) * wG
			+ pbr_detail(pbr_soil, p / 2.6) * wS
			+ pbr_detail(pbr_asphalt, p / 5.5) * wA;
		// 2 段目の大きなスケールも重ねて、繰り返し模様を目立たなくする
		vec3 det2 = pbr_detail(pbr_grass, p / 23.0) * wG + pbr_detail(pbr_soil, p / 19.0) * wS + vec3(wA);
		c *= mix(vec3(1.0), det * mix(vec3(1.0), det2, 0.5), pf * 0.6);
		float lum = dot(c, vec3(0.299, 0.587, 0.114));
		c = max(mix(vec3(lum), c, 1.0 + 0.3 * wG * pf), 0.0);
		// 凹凸：接線空間の xy を世界の x・z の傾きとして足す（地面はほぼ水平）
		vec2 n2 = (texture(pbr_grass_n, p / 3.0).xy * 2.0 - 1.0) * wG
			+ (texture(pbr_soil_n, p / 2.6).xy * 2.0 - 1.0) * wS
			+ (texture(pbr_asphalt_n, p / 5.5).xy * 2.0 - 1.0) * wA;
		vec3 wp = vec3(n2.x, 0.0, -n2.y) * (0.45 * pf);
		NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(wp, 0.0)).xyz);
	} else {
		c *= 1.0 + (g - 0.5) * 2.0 * grain_strength * fade;
	}
	// 遠くの写真（冬の家並み）の赤紫がかった色みを遠景と同じように少し緑寄りに
	c *= mix(vec3(1.0), vec3(0.96, 1.03, 0.88), smoothstep(800.0, 4000.0, dist));
	c = mix(vec3(dot(c, vec3(0.299, 0.587, 0.114))), c, photo_grade.x);
	c = max(((c - 0.18) * photo_grade.y + 0.18) * photo_grade.z, 0.0);
	if (relief > 0.0) {
		// 太陽が低いほど強く・遠くまで（夕方の空撮のような陰影）
		float rk = 1.0 + 0.7 * sun_low;
		float rf = relief * smoothstep(40.0, 250.0, dist) * (1.0 - smoothstep(3000.0 + 5000.0 * sun_low, 7000.0 + 7000.0 * sun_low, dist));
		if (rf > 0.001) {
			vec3 lw = vec3(0.299, 0.587, 0.114);
			float l0 = dot(texture(photo, UV).rgb, lw);
			float lx = dot(texture(photo, UV + vec2(photo_texel.x * 2.0, 0.0)).rgb, lw);
			float lz = dot(texture(photo, UV + vec2(0.0, photo_texel.y * 2.0)).rgb, lw);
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
			vec3 wn = normalize(vec3(-grad.x, 1.0, -grad.y));
			NORMAL = normalize(NORMAL + (VIEW_MATRIX * vec4(wn - vec3(0.0, 1.0, 0.0), 0.0)).xyz);
		}
	}
	float cs = cloud_shadow_on * texture(cloud_shadow, (world_pos.xz - cloud_rect.xy) * cloud_rect.z).r;
	ALBEDO = c * (1.0 - 0.38 * cs);
	ROUGHNESS = 0.95;
}
