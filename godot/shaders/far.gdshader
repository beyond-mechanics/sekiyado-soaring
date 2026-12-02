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

void fragment() {
	vec2 p = world_pos.xz;
	vec3 col;
	if (abs(p.x) < lc_half.x && abs(p.y) < lc_half.x) {
		col = class_color(texture(lc_mid, (p + lc_half.x) / (2.0 * lc_half.x)).r);
	} else {
		col = class_color(texture(lc_far, (p + lc_half.y) / (2.0 * lc_half.y)).r);
	}
	float cs = cloud_shadow_on * texture(cloud_shadow, (world_pos.xz - cloud_rect.xy) * cloud_rect.z).r;
	ALBEDO = col * (1.0 - 0.38 * cs);
	ROUGHNESS = 1.0;
}
