// 樹木：葉 3 種＋樹皮＋竹を 1 枚にまとめたテクスチャ（src/world/trees.js が描いたもの）。
// テクスチャの左 3/4 が葉で、そこにだけ個体ごとの色（紅葉・濃淡）を掛ける。風下へ少し傾き、ゆっくり揺れる。
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_disabled;

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D bark : source_color, filter_linear_mipmap, repeat_enable;   // 樹皮の写真素材（ケヤキ、Poly Haven CC0）。幹の明るさのむらだけ使う
uniform float bark_on = 0.0;
// 冬の裸木の樹冠（細い枝先の扇形の絵、tools/make_leaf_atlas.py twigs）。インスタンスの色の a < 0.75 が裸木（scenery.gd）。
// 裸木の葉の板（左 1/4 の広葉樹の領域）は葉の代わりにこの絵を貼る
uniform sampler2D twig : source_color, filter_linear_mipmap, repeat_disable;
uniform float twig_on = 0.0;
uniform vec2 wind = vec2(0.0);   // 風の向き×風速 [m/s]（ワールド座標 x, z）
uniform float leaf_limit = 0.75;
uniform float mip_alpha = 0.45;   // 縮小 1 段ごとに不透明度を何倍持ち上げるか // テクスチャの u がこれより左を「葉」とみなす（ヨシは全体が葉なので 1.01）

varying float leaf;
varying float bare;
varying float crown_hide;   // 樹冠の水平な板（UV2.x = 1、scenery.gd）を低い角度から見たときに消す度合い

void vertex() {
	leaf = step(UV.x, leaf_limit);
	bare = twig_on * step(COLOR.a, 0.75) * step(UV.x, 0.25);
	vec3 wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = max(0.0, VERTEX.y);                       // 形は高さ 1 に正規化されている
	float sway = sin(TIME * 0.9 + wpos.x * 0.05 + wpos.z * 0.04) * 0.5 + 0.5;
	float tall = length(MODEL_MATRIX[1].xyz);           // 木の高さ [m]
	vec2 bend = wind * 0.006 * h * h * tall * (0.6 + 0.4 * sway);
	bend += leaf * wind * 0.004 * sin(TIME * 3.1 + wpos.x * 0.7 + VERTEX.y * 5.0);
	// ワールド座標の曲げ [m] をモデル座標へ戻す
	vec3 local_bend = inverse(mat3(MODEL_MATRIX)) * vec3(bend.x, 0.0, bend.y);
	VERTEX += local_bend;
	// 水平な板は見下ろす角度が 20° より浅いと消し、35° で完全に出す（地上から見ると棚のような線になる）
	float elev = normalize(CAMERA_POSITION_WORLD - wpos).y;
	crown_hide = UV2.x * (1.0 - smoothstep(0.34, 0.57, elev));
}

void fragment() {
	vec4 t = texture(atlas, UV);
	ALBEDO = t.rgb * mix(vec3(1.0), COLOR.rgb, leaf);
	if (bare > 0.5) {
		// 枝の絵：個体差は明るさだけ（インスタンスの色は残った枯れ葉の茶色）
		t = texture(twig, vec2(UV.x * 4.0, UV.y));
		ALBEDO = t.rgb * (0.8 + 0.5 * dot(COLOR.rgb, vec3(0.333)));
	}
	if (bark_on > 0.5 && leaf < 0.5) {
		vec3 b = texture(bark, UV * vec2(6.0, 3.0)).rgb / (textureLod(bark, vec2(0.5), 12.0).rgb + 1e-3);
		ALBEDO *= mix(vec3(1.0), vec3(dot(b, vec3(0.333))), 0.75 * (1.0 - smoothstep(30.0, 150.0, length(VERTEX))));
	}
	// 遠くでは縮小（ミップ）で葉の不透明度が平均されて薄まり、切り抜きで葉が消えて幹だけの「棒」に見える。
	// 縮小の段数に応じて不透明度を持ち上げ、遠くの木も樹冠のかたまりとして残す
	vec2 px = UV * vec2(textureSize(atlas, 0));
	float mip = max(0.0, 0.5 * log2(max(dot(dFdx(px), dFdx(px)), dot(dFdy(px), dFdy(px)))));
	ALPHA = t.a * (1.0 + mip * mip_alpha * leaf) * (1.0 - crown_hide);
	// 冬の落葉樹の幹・枝：遠くでは細い枝先の灰色に溶けて見えるので、明るい樹皮色を灰褐色へ沈める（上空から見て「棒」が並ばない）
	float far_k = smoothstep(60.0, 450.0, length(VERTEX));
	ALBEDO = mix(ALBEDO, vec3(dot(ALBEDO, vec3(0.333))) * vec3(0.55, 0.50, 0.46), (1.0 - leaf) * far_k * 0.8);
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	ROUGHNESS = 0.9;
	// 裏から見た葉の板が真っ黒にならないよう、法線を視線側へ向ける
	if (!FRONT_FACING) { NORMAL = -NORMAL; }
	BACKLIGHT = vec3(0.25) * leaf;
}
