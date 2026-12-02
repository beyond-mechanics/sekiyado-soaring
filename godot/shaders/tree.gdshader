// 樹木：葉 3 種＋樹皮＋竹を 1 枚にまとめたテクスチャ（src/world/trees.js が描いたもの）。
// テクスチャの左 3/4 が葉で、そこにだけ個体ごとの色（紅葉・濃淡）を掛ける。風下へ少し傾き、ゆっくり揺れる。
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_disabled;

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform vec2 wind = vec2(0.0);   // 風の向き×風速 [m/s]（ワールド座標 x, z）
uniform float leaf_limit = 0.75; // テクスチャの u がこれより左を「葉」とみなす（ヨシは全体が葉なので 1.01）

varying float leaf;

void vertex() {
	leaf = step(UV.x, leaf_limit);
	vec3 wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = max(0.0, VERTEX.y);                       // 形は高さ 1 に正規化されている
	float sway = sin(TIME * 0.9 + wpos.x * 0.05 + wpos.z * 0.04) * 0.5 + 0.5;
	float tall = length(MODEL_MATRIX[1].xyz);           // 木の高さ [m]
	vec2 bend = wind * 0.006 * h * h * tall * (0.6 + 0.4 * sway);
	bend += leaf * wind * 0.004 * sin(TIME * 3.1 + wpos.x * 0.7 + VERTEX.y * 5.0);
	// ワールド座標の曲げ [m] をモデル座標へ戻す
	vec3 local_bend = inverse(mat3(MODEL_MATRIX)) * vec3(bend.x, 0.0, bend.y);
	VERTEX += local_bend;
}

void fragment() {
	vec4 t = texture(atlas, UV);
	ALBEDO = t.rgb * mix(vec3(1.0), COLOR.rgb, leaf);
	ALPHA = t.a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	ROUGHNESS = 0.9;
	// 裏から見た葉の板が真っ黒にならないよう、法線を視線側へ向ける
	if (!FRONT_FACING) { NORMAL = -NORMAL; }
	BACKLIGHT = vec3(0.25) * leaf;
}
